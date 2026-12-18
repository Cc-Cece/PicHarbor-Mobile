package com.cccece.picharbor

import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

@Composable
fun MediaInformationScreen(vm:HarborViewModel,data:HarborUiData) {
    ProductBottomSheet("照片详情",vm::back){MediaInformationContent(vm,data)}
}

@Composable
fun PhotoDestinationStatusSection(media:MediaEntry,data:HarborUiData,destinations:List<ResolvedDestination>) {
    ProductSection("各目的地状态") {
        destinations.forEach { dest ->
            val (label, dotColor) = if(dest.isRealGoogle) {
                when(data.status(media)) {
                    "uploaded"->"已备份" to DestinationStatus.HEALTHY.color
                    "uploading"->"备份中" to MaterialTheme.colorScheme.primary
                    "warning"->"动态部分未确认" to DestinationStatus.REAUTH_REQUIRED.color
                    "error"->"需要处理" to DestinationStatus.FAILED.color
                    "pending"->"等待处理" to DestinationStatus.REAUTH_REQUIRED.color
                    else->if(data.settings.account.isEmpty())"未连接" to DestinationStatus.DISABLED.color else "未备份" to DestinationStatus.DISABLED.color
                }
            } else if(!dest.enabled) {
                "未启用" to DestinationStatus.DISABLED.color
            } else if(dest.status==DestinationStatus.REAUTH_REQUIRED) {
                if(DestinationMockData.isBackedForDestination(dest,media,data))"已备份 · 需重新登录" to DestinationStatus.REAUTH_REQUIRED.color
                else "需重新登录" to DestinationStatus.REAUTH_REQUIRED.color
            } else if(DestinationMockData.isBackedForDestination(dest,media,data)) {
                "已备份" to DestinationStatus.HEALTHY.color
            } else {
                "未备份" to DestinationStatus.DISABLED.color
            }
            Row(
                modifier=Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=12.dp),
                verticalAlignment=Alignment.CenterVertically,
                horizontalArrangement=Arrangement.spacedBy(10.dp)
            ) {
                DestinationPlatformIcon(dest.platform,dest.enabled,size=32.dp)
                Row(
                    modifier=Modifier.weight(1f),
                    verticalAlignment=Alignment.CenterVertically,
                    horizontalArrangement=Arrangement.spacedBy(6.dp)
                ) {
                    LText(dest.name,style=MaterialTheme.typography.bodyMedium)
                    if(!dest.isRealGoogle)DestinationMockTag()
                }
                DestinationStatusDot(dotColor)
                LText(
                    label,
                    style=MaterialTheme.typography.bodySmall,
                    color=if(dotColor==DestinationStatus.DISABLED.color)MaterialTheme.colorScheme.onSurfaceVariant else dotColor
                )
            }
        }
    }
}

@Composable
fun MediaInformationContent(vm:HarborViewModel,data:HarborUiData) {
    val media=vm.activeMedia
    if(media==null) {
        EmptyState("没有可显示的项目","调整筛选条件或相册访问权限。")
        return
    }
    val pair=LivePhotoPairing.findPair(media,data.media)
    val destinations=rememberResolvedDestinations(vm,data)
    ProductSection("资源") {
        ProductValue("文件名",media.name,false)
        ProductValue("文件大小",formatSize(media.size))
        ProductValue("类型",media.mime,false)
        ProductValue("所在文件夹",media.folderName,false)
        if(pair!=null){ProductValue("动态视频",pair.name,false);ProductValue("视频大小",formatSize(pair.size))}
    }
    ProductSection("备份") {
        ProductValue("当前状态",data.itemMap[media.id]?.let{itemPhaseLabel(it)}?:phaseLabel(if(data.backed(media))"done" else "queued"))
        data.backupMap[media.id]?.let{ProductValue("备份时的画质设置",qualityName(it.quality))}
    }
    if(destinations.size>1) {
        PhotoDestinationStatusSection(media,data,destinations)
    }
}
