@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package com.cccece.picharbor

import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Bitmap
import android.net.http.SslError
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import android.webkit.*
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.lifecycleScope
import androidx.webkit.ProxyConfig as WebViewProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URI
import java.net.URLDecoder
import java.util.Locale
import java.util.concurrent.Executor

internal object LoginWebViewProxy {
    const val GOOGLE_LOGIN_URL = "https://accounts.google.com/EmbeddedSetup"

    data class Rule(
        val proxyRule: String,
        val host: String,
        val port: Int,
        val username: String? = null,
        val password: String? = null
    )

    enum class Status {
        PREPARING,
        PROXIED_OFFICIAL,
        PROXIED_USER,
        DIRECT_DISABLED,
        DIRECT_PROXY_FAILED,
        DIRECT_UNSUPPORTED
    }

    fun parseRule(proxyUrl: String): Rule? {
        val trimmed = proxyUrl.trim()
        if (trimmed.isEmpty()) return null
        val uri = runCatching { URI(trimmed) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return null
        if (scheme !in setOf("http", "https")) return null
        val host = uri.host?.takeIf { it.isNotBlank() } ?: return null
        val port = uri.port
        if (port !in 1..65535) return null
        val rawUserInfo = uri.rawUserInfo
        val (username, password) = if (rawUserInfo != null) {
            val sep = rawUserInfo.indexOf(':')
            if (sep >= 0) {
                decodeUserPart(rawUserInfo.substring(0, sep)) to decodeUserPart(rawUserInfo.substring(sep + 1))
            } else {
                decodeUserPart(rawUserInfo) to ""
            }
        } else {
            null to null
        }
        return Rule(
            proxyRule = "$scheme://$host:$port",
            host = host,
            port = port,
            username = username,
            password = password
        )
    }

    private fun decodeUserPart(part: String): String =
        runCatching { URLDecoder.decode(part, "UTF-8") }.getOrDefault(part)

    fun bannerMessage(status: Status): String = when (status) {
        Status.PREPARING -> ""
        Status.PROXIED_OFFICIAL -> "当前登录已通过官方内置节点连接"
        Status.PROXIED_USER -> "当前登录已通过已启用的代理连接"
        Status.DIRECT_DISABLED -> "当前未启用代理，正在直连 Google；若无法加载，请先启用官方节点或代理配置。"
        Status.DIRECT_PROXY_FAILED -> "代理节点当前不可用，已尝试直连 Google；若无法访问，请检查节点设置后重试。"
        Status.DIRECT_UNSUPPORTED -> "当前系统 WebView 不支持应用内代理，已尝试直连 Google；若无法加载，请更新系统 WebView 或使用系统代理。"
    }

    fun isWarning(status: Status): Boolean =
        status == Status.DIRECT_PROXY_FAILED || status == Status.DIRECT_UNSUPPORTED

    fun isProxied(status: Status): Boolean =
        status == Status.PROXIED_OFFICIAL || status == Status.PROXIED_USER
}

/** Native app chrome around Google's unchanged EmbeddedSetup page. */
class LoginActivity : ComponentActivity() {
    private lateinit var web: WebView
    private var loading by mutableStateOf(true)
    private var pageProgress by mutableIntStateOf(0)
    private var pageError by mutableStateOf("")
    private var proxyStatus by mutableStateOf(LoginWebViewProxy.Status.PREPARING)
    private val handler = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { runnable ->
        if (Looper.myLooper() == Looper.getMainLooper()) runnable.run() else handler.post(runnable)
    }
    private var finished = false
    private var proxyOverrideApplied = false
    private var activeProxyRule: LoginWebViewProxy.Rule? = null
    private var proxyAuthAttempts = 0
    private var proxyJob: Job? = null
    private val poll = object : Runnable {
        override fun run() {
            capture()
            if (!finished) handler.postDelayed(this, 500)
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        web = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            // Preserve the real WebView UA and the already validated login chain.
            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView, value: Int) { pageProgress = value }
            }
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    val uri = request.url
                    val host = uri.host.orEmpty().lowercase(Locale.ROOT)
                    val allowed = uri.scheme == "https" && (host == "google.com" || host.endsWith(".google.com"))
                    if (!allowed && request.isForMainFrame) pageError = "请留在 Google 登录页面完成验证。"
                    if (uri.isHierarchical && uri.getQueryParameter("error") == "disallowed_useragent") blocked()
                    return !allowed
                }
                override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
                    loading = true; pageProgress = 0; pageError = ""; capture()
                }
                override fun onPageFinished(view: WebView, url: String?) {
                    loading = false; capture()
                    view.evaluateJavascript("""(function(){var t=document.body?document.body.innerText:'';return /disallowed_useragent|This browser or app may not be secure|此浏览器或应用可能不安全|这个浏览器或应用可能不安全/i.test(t)})()""") {
                        if (it == "true" && !finished) blocked()
                    }
                }
                override fun onReceivedHttpAuthRequest(view: WebView, authHandler: HttpAuthHandler, host: String, realm: String) {
                    val rule = activeProxyRule
                    if (rule?.username != null && host.equals(rule.host, ignoreCase = true) && proxyAuthAttempts < 2) {
                        proxyAuthAttempts++
                        authHandler.proceed(rule.username, rule.password.orEmpty())
                    } else {
                        super.onReceivedHttpAuthRequest(view, authHandler, host, realm)
                    }
                }
                override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                    if (request.isForMainFrame) { loading = false; pageError = "暂时无法连接 Google，请检查网络后重试。" }
                }
                override fun onReceivedSslError(view: WebView, sslHandler: SslErrorHandler, error: SslError) {
                    sslHandler.cancel(); loading = false
                    pageError = "暂时无法建立安全连接，请检查网络和手机时间后重试。"
                }
            }
        }
        setContent {
            val settings by (application as PicHarborApp).graph.preferences.flow.collectAsState(initial=HarborSettings())
            MobileLocale(settings.language) { PicHarborTheme(settings) {
                val compact=LocalConfiguration.current.screenHeightDp<480
                val keyboard=WindowInsets.ime.getBottom(LocalDensity.current)>0
                val statusMessage=LoginWebViewProxy.bannerMessage(proxyStatus)
                BackHandler { if(web.canGoBack())web.goBack() else finish() }
                Scaffold(modifier=Modifier.imePadding(),topBar={
                    TopAppBar(title={LText("登录 Google")},navigationIcon={
                        IconButton(onClick={finish()}){LIcon(Icons.Outlined.Close,"取消登录")}
                    },actions={LIcon(Icons.Outlined.Lock,null,tint=MaterialTheme.colorScheme.primary,modifier=Modifier.padding(end=20.dp).size(20.dp))})
                }) { padding ->
                    Column(Modifier.fillMaxSize().padding(padding)) {
                        AnimatedVisibility(!compact&&!keyboard) {
                          Row(Modifier.fillMaxWidth().padding(horizontal=20.dp,vertical=12.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                            Surface(shape=MaterialTheme.shapes.medium,color=MaterialTheme.colorScheme.primaryContainer) {
                                LIcon(Icons.Outlined.CloudDone,null,tint=MaterialTheme.colorScheme.primary,modifier=Modifier.padding(12.dp).size(26.dp))
                            }
                            Column(Modifier.weight(1f)) {
                                LText("连接账号，安心备份",style=MaterialTheme.typography.titleMedium)
                                LText("在 Google 页面完成登录和验证",style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                          }
                        }
                        Surface(color=MaterialTheme.colorScheme.surfaceContainerLow,modifier=Modifier.fillMaxWidth()) {
                            Row(Modifier.padding(horizontal=20.dp,vertical=10.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                                LIcon(Icons.Outlined.Lock,null,modifier=Modifier.size(14.dp),tint=MaterialTheme.colorScheme.primary)
                                LText("Google 登录 · HTTPS",style=MaterialTheme.typography.labelMedium,modifier=Modifier.weight(1f))
                                AnimatedContent(proxyStatus to loading,label="login-status") { (mode, pending) ->
                                    val label = when {
                                        mode == LoginWebViewProxy.Status.PREPARING -> "正在准备代理"
                                        pending -> "正在加载"
                                        else -> "请继续登录"
                                    }
                                    LText(label,style=MaterialTheme.typography.labelSmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                        AnimatedVisibility(statusMessage.isNotEmpty()) {
                            val warning = LoginWebViewProxy.isWarning(proxyStatus)
                            val proxied = LoginWebViewProxy.isProxied(proxyStatus)
                            val container = when {
                                warning -> MaterialTheme.colorScheme.tertiaryContainer
                                proxied -> MaterialTheme.colorScheme.secondaryContainer
                                else -> MaterialTheme.colorScheme.surfaceContainerHigh
                            }
                            val contentColor = when {
                                warning -> MaterialTheme.colorScheme.onTertiaryContainer
                                proxied -> MaterialTheme.colorScheme.onSecondaryContainer
                                else -> MaterialTheme.colorScheme.onSurfaceVariant
                            }
                            val icon = when {
                                warning -> Icons.Outlined.ErrorOutline
                                proxied -> Icons.Outlined.CheckCircle
                                else -> Icons.Outlined.Info
                            }
                            Surface(color=container,modifier=Modifier.fillMaxWidth().animateContentSize()) {
                                Row(Modifier.padding(start=20.dp,end=12.dp,top=6.dp,bottom=6.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                                    LIcon(icon,null,modifier=Modifier.size(16.dp),tint=contentColor)
                                    LText(statusMessage,modifier=Modifier.weight(1f),style=MaterialTheme.typography.bodySmall,color=contentColor)
                                    if(proxyStatus==LoginWebViewProxy.Status.DIRECT_PROXY_FAILED&&pageError.isEmpty()) {
                                        TextButton(onClick=::retry){LText("重试")}
                                    }
                                }
                            }
                        }
                        AnimatedVisibility(loading&&pageError.isEmpty()) {
                            val value by animateFloatAsState(pageProgress/100f,tween(160),label="login-progress")
                            if(proxyStatus==LoginWebViewProxy.Status.PREPARING) {
                                LinearProgressIndicator(modifier=Modifier.fillMaxWidth())
                            } else {
                                LinearProgressIndicator(progress={value},modifier=Modifier.fillMaxWidth())
                            }
                        }
                        AnimatedVisibility(pageError.isNotEmpty()) {
                            Surface(color=MaterialTheme.colorScheme.errorContainer,modifier=Modifier.fillMaxWidth().animateContentSize()) {
                                Row(Modifier.padding(start=20.dp,end=12.dp,top=8.dp,bottom=8.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                                    LIcon(Icons.Outlined.Info,null,tint=MaterialTheme.colorScheme.onErrorContainer)
                                    LText(pageError,modifier=Modifier.weight(1f),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onErrorContainer)
                                    TextButton(onClick=::retry){LText("重试")}
                                }
                            }
                        }
                        // Google's own content keeps its styling; no injected CSS or credential JS bridge.
                        AndroidView(factory={web},modifier=Modifier.fillMaxWidth().weight(1f).background(Color.White))
                        AnimatedVisibility(!keyboard&&!compact) {
                            LText("登录成功后将自动返回 PicHarbor",style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier=Modifier.fillMaxWidth().padding(horizontal=20.dp,vertical=12.dp))
                        }
                    }
                }
            }
        }
        }
        val saved = savedInstanceState?.getBundle("google_web_state")
        prepareProxyAndLoad(savedWebState = saved, reloadExisting = false)
    }

    private fun prepareProxyAndLoad(savedWebState: Bundle? = null, reloadExisting: Boolean = false) {
        proxyJob?.cancel()
        proxyStatus = LoginWebViewProxy.Status.PREPARING
        pageError = ""
        loading = true
        proxyJob = lifecycleScope.launch {
            val graph = (application as PicHarborApp).graph
            val resolution = withContext(Dispatchers.IO) {
                graph.startup.await()
                graph.proxy.resolveWebViewProxy()
            }
            if (isFinishing || isDestroyed) return@launch
            when (resolution) {
                is LoginProxyResolution.Proxied -> {
                    val rule = LoginWebViewProxy.parseRule(resolution.proxyUrl)
                    if (rule == null) {
                        proxyStatus = LoginWebViewProxy.Status.DIRECT_PROXY_FAILED
                        clearProxyOverrideIfNeeded { loadLoginPage(savedWebState, reloadExisting) }
                    } else if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
                        activeProxyRule = null
                        proxyStatus = LoginWebViewProxy.Status.DIRECT_UNSUPPORTED
                        loadLoginPage(savedWebState, reloadExisting)
                    } else {
                        activeProxyRule = rule
                        proxyAuthAttempts = 0
                        proxyOverrideApplied = true
                        val config = WebViewProxyConfig.Builder()
                            .addProxyRule(rule.proxyRule)
                            .build()
                        val applied = runCatching {
                            ProxyController.getInstance().setProxyOverride(config, mainExecutor) {
                                if (!isFinishing && !isDestroyed) {
                                    proxyStatus = if (resolution.officialManaged) {
                                        LoginWebViewProxy.Status.PROXIED_OFFICIAL
                                    } else {
                                        LoginWebViewProxy.Status.PROXIED_USER
                                    }
                                    loadLoginPage(savedWebState, reloadExisting)
                                }
                            }
                        }
                        if (applied.isFailure) {
                            proxyOverrideApplied = false
                            activeProxyRule = null
                            proxyStatus = LoginWebViewProxy.Status.DIRECT_PROXY_FAILED
                            loadLoginPage(savedWebState, reloadExisting)
                        }
                    }
                }
                LoginProxyResolution.DirectNotEnabled -> {
                    proxyStatus = LoginWebViewProxy.Status.DIRECT_DISABLED
                    clearProxyOverrideIfNeeded { loadLoginPage(savedWebState, reloadExisting) }
                }
                is LoginProxyResolution.DirectUnavailable -> {
                    proxyStatus = LoginWebViewProxy.Status.DIRECT_PROXY_FAILED
                    clearProxyOverrideIfNeeded { loadLoginPage(savedWebState, reloadExisting) }
                }
            }
        }
    }

    private fun loadLoginPage(savedWebState: Bundle?, reloadExisting: Boolean) {
        if (isFinishing || isDestroyed) return
        if (reloadExisting && web.url?.startsWith("https://") == true) {
            web.reload()
            handler.removeCallbacks(poll)
            handler.post(poll)
            return
        }
        CookieManager.getInstance().apply {
            setAcceptCookie(true)
            if (savedWebState != null && web.restoreState(savedWebState) != null) {
                handler.removeCallbacks(poll)
                handler.post(poll)
            } else {
                removeAllCookies {
                    if (!isFinishing && !isDestroyed) {
                        web.loadUrl(LoginWebViewProxy.GOOGLE_LOGIN_URL)
                        handler.removeCallbacks(poll)
                        handler.post(poll)
                    }
                }
            }
        }
    }

    private fun clearProxyOverrideIfNeeded(onCleared: (() -> Unit)? = null) {
        activeProxyRule = null
        proxyAuthAttempts = 0
        if (!proxyOverrideApplied || !WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
            proxyOverrideApplied = false
            onCleared?.invoke()
            return
        }
        proxyOverrideApplied = false
        val result = runCatching {
            ProxyController.getInstance().clearProxyOverride(mainExecutor) {
                onCleared?.invoke()
            }
        }
        if (result.isFailure) onCleared?.invoke()
    }

    private fun retry() {
        prepareProxyAndLoad(savedWebState = null, reloadExisting = true)
    }
    private fun capture() {
        if (finished) return
        val cookie = CookieManager.getInstance().getCookie("https://accounts.google.com/") ?: return
        val token = cookie.split(';').map { it.trim() }.firstOrNull { it.startsWith("oauth_token=") }
            ?.substringAfter('=')?.takeIf { it.length in 16..8192 } ?: return
        finished = true
        setResult(RESULT_OK, Intent().putExtra("oauth_token", token)); finish()
    }
    private fun blocked() {
        if (finished) return
        finished = true
        setResult(RESULT_FIRST_USER, Intent().putExtra("error", "WEBVIEW_LOGIN_REJECTED")); finish()
    }
    override fun finish() {
        proxyJob?.cancel()
        clearProxyOverrideIfNeeded()
        super.finish()
    }
    override fun onSaveInstanceState(outState: Bundle) {
        if(::web.isInitialized)outState.putBundle("google_web_state",Bundle().also { web.saveState(it) })
        super.onSaveInstanceState(outState)
    }
    override fun onDestroy() {
        proxyJob?.cancel()
        handler.removeCallbacksAndMessages(null)
        if (!isChangingConfigurations) {
            clearProxyOverrideIfNeeded()
        }
        if (::web.isInitialized) { web.stopLoading(); web.destroy() }
        if(!isChangingConfigurations) {
            CookieManager.getInstance().removeAllCookies { CookieManager.getInstance().flush() }
            WebStorage.getInstance().deleteAllData()
        }
        super.onDestroy()
    }
}
