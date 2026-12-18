package com.cccece.picharbor

/** Product destinations are shared in meaning, while rendering stays native. */
enum class MobilePage(val route:String) {
    Photos("photos"), Backup("backup"), Activity("activity"), Settings("settings"),
    Preferences("preferences"), Checks("checks"), Pipeline("pipeline"), Scope("folders"),
    Network("network"), Proxy("proxy"), PluginCenter("plugin-center"), PluginDetail("plugin-detail"), PluginAbout("plugin-about"), ProxyProfiles("proxy-profiles"), ProxyEditor("proxy-editor"), ProxyProfile("proxy-profile"),
    Archives("archives"), ArchiveSettings("archive-settings"), Interface("interface"),
    Accounts("accounts"), Connection("connection"), Permissions("permissions"), Background("background-settings"),
    Destinations("destinations"), DestinationAdd("destination-add"), DestinationConnect("destination-connect"), DestinationDetail("destination-detail"), DestinationAbout("destination-about"),
    Diagnostics("diagnostics"), About("about"), More("more"), Detail("detail"), Information("information"),
    TaskDetail("task-detail"), TaskProxy("task-proxy"), Batch("job-details"),
    Computer("live-link"), Cleanup("free-space"), BackupList("backup-list");
    val root get()=this in roots
    companion object {
        val roots get()=listOf(Photos,Backup,Activity,Settings)
        fun from(route:String)=entries.firstOrNull{it.route==route}
            ?:error("Unknown mobile destination: $route")
    }
}

data class MobileNavigationEntry(val page:MobilePage,val media:String="",val item:String="",val job:String="",val profile:String="",val status:String="all",val archived:Boolean=false,val key:String=java.util.UUID.randomUUID().toString(),val plugin:String="",val destination:String="")
