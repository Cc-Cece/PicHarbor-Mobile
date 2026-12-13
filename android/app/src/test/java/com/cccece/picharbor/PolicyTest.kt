package com.cccece.picharbor

import org.junit.Assert.*
import org.junit.Test
import java.time.*

class PolicyTest {
    private val media=MediaEntry("uri","test.jpg","image/jpeg",123,456,456,"camera","Camera")
    private val record=BackupRecord("a","uri","sha1","sha256","remote",123,456,"original","uploaded",1000,"original:automatic:current")
    @Test fun changedMediaInvalidatesEvidence() {
        assertTrue(BackupPolicy.matches(media,record))
        assertFalse(BackupPolicy.matches(media.copy(size=124),record))
        assertTrue(BackupPolicy.matches(media.copy(modified=457),record))
        assertFalse(BackupPolicy.matches(media,record.copy(remoteKey="")))
        assertFalse(BackupPolicy.matches(media,null))
    }
    @Test fun defaultBackedUpMatchModeIsRelaxed() {
        assertEquals(BackupPolicy.MODE_RELAXED, HarborSettings().backedUpMatchMode)
        assertEquals(BackupPolicy.MODE_RELAXED, BackupPolicy.normalizeMatchMode(null))
        assertEquals(BackupPolicy.MODE_RELAXED, BackupPolicy.normalizeMatchMode(""))
        assertEquals(BackupPolicy.MODE_RELAXED, BackupPolicy.normalizeMatchMode("unknown"))
        assertEquals(BackupPolicy.MODE_STRICT, BackupPolicy.normalizeMatchMode("strict"))
    }
    @Test fun modificationTimestampDriftDoesNotRetriggerInEitherMode() {
        val drifted = media.copy(modified = 999)
        val edited = media.copy(size = 999, modified = 999)
        val policy = BackupPolicy.mediaPolicy("original", "automatic", "current")
        for (mode in listOf(BackupPolicy.MODE_RELAXED, BackupPolicy.MODE_STRICT)) {
            assertTrue(BackupPolicy.matches(drifted, record, quality = "original", matchMode = mode, mediaPolicy = policy))
            assertFalse(BackupPolicy.matches(edited, record, quality = "original", matchMode = mode, mediaPolicy = policy))
        }
    }
    @Test fun mediaPolicyChangeSkipsInRelaxedAndReuploadsInStrict() {
        val records = mapOf(media.id to record)
        val relaxedChangedQuality = HarborSettings(account = "a", quality = "saver", backedUpMatchMode = BackupPolicy.MODE_RELAXED)
        val strictChangedQuality = HarborSettings(account = "a", quality = "saver", backedUpMatchMode = BackupPolicy.MODE_STRICT)
        val relaxedChangedLive = HarborSettings(account = "a", livePhotoPairing = "motion", backedUpMatchMode = BackupPolicy.MODE_RELAXED)
        val strictChangedLive = HarborSettings(account = "a", livePhotoPairing = "motion", backedUpMatchMode = BackupPolicy.MODE_STRICT)

        assertTrue(BackupEnqueuePolicy.shouldSkipBackedUp(LivePhotoPairing.backed(media, listOf(media), records, relaxedChangedQuality), full = false))
        assertFalse(BackupEnqueuePolicy.shouldSkipBackedUp(LivePhotoPairing.backed(media, listOf(media), records, strictChangedQuality), full = false))
        assertTrue(BackupEnqueuePolicy.shouldSkipBackedUp(LivePhotoPairing.backed(media, listOf(media), records, relaxedChangedLive), full = false))
        assertFalse(BackupEnqueuePolicy.shouldSkipBackedUp(LivePhotoPairing.backed(media, listOf(media), records, strictChangedLive), full = false))
    }
    @Test fun incrementalDialogEstimateMatchesExecutionInBothModes() {
        val samePolicy = MediaEntry("m-same", "a.jpg", "image/jpeg", 100, 10, 10, "cam", "Camera")
        val oldPolicy = MediaEntry("m-old", "b.jpg", "image/jpeg", 200, 20, 20, "cam", "Camera")
        val drifted = MediaEntry("m-drift", "c.jpg", "image/jpeg", 300, 999, 30, "cam", "Camera")
        val edited = MediaEntry("m-edit", "d.jpg", "image/jpeg", 450, 999, 40, "cam", "Camera")
        val unbacked = MediaEntry("m-new", "e.jpg", "image/jpeg", 500, 50, 50, "cam", "Camera")
        val all = listOf(samePolicy, oldPolicy, drifted, edited, unbacked)

        val backups = listOf(
            BackupRecord("a", "m-same", "s1", "h1", "rk1", 100, 10, "quota", "uploaded", 1000, "quota:automatic:current"),
            BackupRecord("a", "m-old", "s2", "h2", "rk2", 200, 20, "original", "uploaded", 1000, "original:automatic:current"),
            BackupRecord("a", "m-drift", "s3", "h3", "rk3", 300, 30, "quota", "uploaded", 1000, "quota:automatic:current"),
            BackupRecord("a", "m-edit", "s4", "h4", "rk4", 400, 40, "quota", "uploaded", 1000, "quota:automatic:current")
        )
        val recordMap = backups.associateBy { it.mediaId }

        for ((mode, expectedSkipped) in listOf(BackupPolicy.MODE_RELAXED to 3, BackupPolicy.MODE_STRICT to 2)) {
            val settings = HarborSettings(account = "a", quality = "quota", backedUpMatchMode = mode)
            val ui = HarborUiData(settings, all, backups, emptyList(), emptyList(), TransferProgress(), "")
            val executionSkipped = ui.scope.count {
                BackupEnqueuePolicy.shouldSkipBackedUp(LivePhotoPairing.backed(it, all, recordMap, settings), full = false)
            }
            assertEquals(expectedSkipped, ui.scopedBackedUpCount)
            assertEquals(ui.scopedBackedUpCount, executionSkipped)
            assertEquals(ui.scope.size - expectedSkipped, ui.pending.size)
        }
    }
    @Test fun explicitCameraScopeDoesNotIncludeScreenshotsOrSafLookalikes() {
        val settings=HarborSettings(allFolders=false)
        assertTrue(settings.includes(media))
        assertFalse(settings.includes(media.copy(folderName="Screenshots")))
        assertFalse(settings.includes(media.copy(source="tree")))
        assertFalse(settings.copy(videos=false).includes(media.copy(mime="video/mp4")))
        assertTrue(settings.copy(folders=setOf("camera")).includes(media.copy(source="tree")))
    }
    @Test fun allFoldersIncludesFutureFoldersWithoutExplicitSelection() {
        val settings=HarborSettings(folders=emptySet(),allFolders=true)
        assertTrue(settings.includes(media.copy(folderKey="new-folder",folderName="New folder")))
        assertTrue(settings.includes(media.copy(folderKey="authorized-tree",folderName="SD",source="tree")))
        assertTrue(settings.folders.isEmpty())
        assertTrue(HarborSettings(folders=emptySet()).includes(media))
        assertFalse(HarborSettings(folders=emptySet(),allFolders=false).includes(media))
    }
    @Test fun allFoldersStillRespectsVideoPreference() {
        val settings=HarborSettings(allFolders=true,videos=false)
        val video=media.copy(mime="video/mp4",folderKey="new-folder")
        assertTrue(settings.includesFolder(video))
        assertFalse(settings.includes(video))
        assertTrue(settings.copy(videos=true).includes(video))
    }
    @Test fun disablingAllFoldersRestoresPreviousChoices() {
        val original=HarborSettings(folders=setOf("@camera","selected"),allFolders=false)
        val restored=original.copy(allFolders=true).copy(allFolders=false)
        assertEquals(original,restored)
        assertTrue(restored.includes(media))
        assertTrue(restored.includes(media.copy(folderKey="selected",folderName="Selected")))
        assertFalse(restored.includes(media.copy(folderKey="new",folderName="New")))
    }
    @Test fun nextDailyCheckRollsToTomorrowAfterChosenTime() {
        val now=ZonedDateTime.of(2026,10,18,3,0,0,0,ZoneId.of("Asia/Shanghai"))
        assertEquals(23*3600000L,SchedulePolicy.nextDelay("02:00",now))
        assertEquals(3600000L,SchedulePolicy.nextDelay("04:00",now))
    }
    @Test fun daylightSavingGapDoesNotCrashOrScheduleInPast() {
        val now=ZonedDateTime.of(2026,3,8,1,0,0,0,ZoneId.of("America/New_York"))
        assertEquals(90*60000L,SchedulePolicy.nextDelay("02:30",now))
        assertTrue(SchedulePolicy.nextDelay("invalid",now)>0)
    }
}
