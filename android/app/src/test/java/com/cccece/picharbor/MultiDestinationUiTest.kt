package com.cccece.picharbor

import org.junit.Assert.*
import org.junit.Test

class MultiDestinationUiTest {
    private fun photo(id: String) =
        MediaEntry(id, "$id.jpg", "image/jpeg", 1024L, 1_700_000_000_000L, 1_700_000_000_000L, "camera", "Camera")

    private fun uiData(
        account: String = "user@gmail.com",
        media: List<MediaEntry> = emptyList(),
        backedIds: Set<String> = emptySet()
    ): HarborUiData {
        val settings = HarborSettings(account = account)
        val records = media.filter { it.id in backedIds }.map {
            BackupRecord(
                account = account,
                mediaId = it.id,
                sha1 = "s-${it.id}",
                sha256 = "h-${it.id}",
                remoteKey = "rk-${it.id}",
                size = it.size,
                modified = it.modified,
                quality = "original",
                origin = "uploaded",
                verifiedAt = 1_000L,
                mediaPolicy = "original:automatic:current"
            )
        }
        return HarborUiData(
            settings = settings,
            media = media,
            backups = records,
            jobs = emptyList(),
            items = emptyList(),
            transfer = TransferProgress(),
            activeJob = ""
        )
    }

    @Test
    fun googleAlwaysAppearsFirstAndDefaultMocksCoverRequiredStates() {
        val data = uiData(account = "user@gmail.com")
        val resolved = DestinationMockData.resolve(
            data = data,
            loginRequired = false,
            googleEnabled = true,
            mocks = DestinationMockData.defaultMocks(),
            googleLastBackupLabel = "Today 12:00"
        )
        assertEquals(4, resolved.size)
        assertTrue(resolved.first().isRealGoogle)
        assertEquals(DestinationPlatform.GOOGLE_PHOTOS, resolved.first().platform)
        assertEquals(DestinationStatus.HEALTHY, resolved.first().status)

        val byPlatform = resolved.associateBy { it.platform }
        assertEquals(DestinationStatus.HEALTHY, byPlatform[DestinationPlatform.ALIYUN_DRIVE]?.status)
        assertEquals(DestinationStatus.REAUTH_REQUIRED, byPlatform[DestinationPlatform.IMMICH]?.status)
        assertTrue(byPlatform[DestinationPlatform.IMMICH]?.isQuotaNearlyFull == true)
        assertEquals(DestinationStatus.DISABLED, byPlatform[DestinationPlatform.QUARK_DRIVE]?.status)
    }

    @Test
    fun settingsSummaryReflectsMultiDestinationAndSingleDestinationFallback() {
        val data = uiData(account = "user@gmail.com")
        val multi = DestinationMockData.resolve(data, false, true, DestinationMockData.defaultMocks(), "")
        assertEquals("4 个目的地 · 1 个需重新登录", DestinationMockData.settingsSummary(multi, data.settings.account))

        val single = DestinationMockData.resolve(data, false, true, emptyList(), "")
        assertEquals("1 个目的地 · user@gmail.com", DestinationMockData.settingsSummary(single, data.settings.account))
    }

    @Test
    fun summaryAndGalleryFiltersProduceConsistentThreeStateCounts() {
        val media = (1..30).map { photo("media_$it") }
        val googleBacked = media.take(15).map { it.id }.toSet()
        val data = uiData(account = "user@gmail.com", media = media, backedIds = googleBacked)
        val destinations = DestinationMockData.resolve(data, false, true, DestinationMockData.defaultMocks(), "")

        val summary = DestinationMockData.summarize(data, destinations)
        assertEquals(media.size, summary.allBacked + summary.partial + summary.notBacked)
        assertEquals(15, summary.perDestinationBacked[DestinationMockData.GOOGLE_ID])
        assertTrue("Expected some partial backups for review", summary.partial > 0)

        val filteredAll = media.filter { DestinationMockData.matchesGalleryFilter(it, data, destinations, emptySet(), "all") }
        val filteredUploaded = media.filter { DestinationMockData.matchesGalleryFilter(it, data, destinations, emptySet(), "uploaded") }
        val filteredPartial = media.filter { DestinationMockData.matchesGalleryFilter(it, data, destinations, emptySet(), "partial") }
        val filteredPending = media.filter { DestinationMockData.matchesGalleryFilter(it, data, destinations, emptySet(), "pending") }

        assertEquals(media.size, filteredAll.size)
        assertEquals(summary.allBacked, filteredUploaded.size)
        assertEquals(summary.partial, filteredPartial.size)
        assertEquals(summary.notBacked, filteredPending.size)

        val googleOnlyFilter = media.filter {
            DestinationMockData.matchesGalleryFilter(it, data, destinations, setOf(DestinationMockData.GOOGLE_ID), "all")
        }
        assertEquals(15, googleOnlyFilter.size)
    }

    @Test
    fun formatStorageSizeHandlesGigabytesAndTerabytes() {
        val gb = 1024L * 1024L * 1024L
        assertEquals("186 GB", DestinationMockData.formatStorageSize(186L * gb))
        assertEquals("2 TB", DestinationMockData.formatStorageSize(2048L * gb))
        assertEquals("1 TB", DestinationMockData.formatStorageSize(1024L * gb))
    }

    @Test
    fun newMockDestinationInheritsGlobalPreferencesAndEachPlatformHasSetupSteps() {
        val global = HarborSettings(
            account = "user@gmail.com",
            allFolders = false,
            folders = setOf("camera", "travel"),
            quality = "saver",
            albumMode = "none",
            wifi = false,
            auto = true,
            backedUpMatchMode = BackupPolicy.MODE_STRICT
        )
        val created = DestinationMockData.createMockDestination(
            platform = DestinationPlatform.WEBDAV,
            global = global,
            accountInput = "nas-user",
            endpointInput = "https://nas.local/dav"
        )
        assertEquals("albums", created.scopeMode)
        assertEquals(setOf("camera", "travel"), created.selectedAlbums)
        assertEquals("saver", created.mediaPolicy)
        assertEquals("none", created.albumMapping)
        assertFalse(created.wifiOnly)
        assertTrue(created.autoBackup)
        assertEquals(BackupPolicy.MODE_STRICT, created.matchMode)

        for (platform in DestinationPlatform.addable) {
            val steps = DestinationMockData.setupGuideSteps(platform)
            assertTrue("Expected 3..5 setup steps for ${platform.id}", steps.size in 3..5)
        }
        assertEquals("https://docs.akihito.dpdns.org/picharbor", DestinationMockData.DOCS_URL)
    }

    @Test
    fun saverNoticeAppliesOnlyToNonGoogleAndGlobalOverridesResetCleanly() {
        val defaultGlobal = HarborSettings(account = "user@gmail.com")
        val freshOriginal = DestinationMockData.createMockDestination(DestinationPlatform.S3, defaultGlobal)
        assertEquals("original", freshOriginal.mediaPolicy)
        assertFalse(freshOriginal.keepAlbumOrganization)

        val saverGlobal = HarborSettings(
            account = "user@gmail.com",
            quality = "saver",
            albumMode = "folder",
            wifi = false,
            auto = true,
            backedUpMatchMode = BackupPolicy.MODE_STRICT
        )
        val inheritedSaver = DestinationMockData.createMockDestination(DestinationPlatform.WEBDAV, saverGlobal)
        assertEquals("saver", inheritedSaver.mediaPolicy)
        assertTrue(inheritedSaver.keepAlbumOrganization)

        val saverData = uiData(account = "user@gmail.com").copy(settings = saverGlobal)
        val resolved = DestinationMockData.resolve(saverData, false, true, listOf(inheritedSaver), "")
        val google = resolved.first { it.isRealGoogle }
        val webdav = resolved.first { it.id == inheritedSaver.id }

        assertFalse(DestinationMockData.showsSaverCompressionNotice(google))
        assertTrue(DestinationMockData.showsSaverCompressionNotice(webdav))
        assertFalse(DestinationMockData.globalOverrides(google, saverGlobal).hasAny)
        assertFalse(DestinationMockData.globalOverrides(webdav, saverGlobal).hasAny)

        val customized = inheritedSaver.copy(
            scopeMode = "date_range",
            mediaPolicy = "original",
            albumMapping = "none",
            wifiOnly = true,
            autoBackup = false,
            matchMode = BackupPolicy.MODE_RELAXED
        )
        val customizedResolved = DestinationMockData.resolve(saverData, false, true, listOf(customized), "")
            .first { it.id == customized.id }
        assertFalse(DestinationMockData.showsSaverCompressionNotice(customizedResolved))
        val overrides = DestinationMockData.globalOverrides(customizedResolved, saverGlobal)
        assertTrue(overrides.hasAny)
        assertTrue(overrides.scope)
        assertTrue(overrides.mediaPolicy)
        assertTrue(overrides.keepAlbumOrganization)
        assertFalse(overrides.albumMapping)
        assertTrue(overrides.wifiOnly)
        assertTrue(overrides.autoBackup)
        assertTrue(overrides.matchMode)

        val reset = DestinationMockData.applyGlobalDefaults(customized, saverGlobal)
        val resetResolved = DestinationMockData.resolve(saverData, false, true, listOf(reset), "")
            .first { it.id == reset.id }
        assertFalse(DestinationMockData.globalOverrides(resetResolved, saverGlobal).hasAny)
        assertTrue(DestinationMockData.showsSaverCompressionNotice(resetResolved))
    }
}
