package com.cccece.picharbor

import org.junit.Assert.*
import org.junit.Test

class CompletedCountMonotonicityTest {
    private val account = "acct@example.com"

    private fun makeMedia(index: Int): MediaEntry = MediaEntry(
        id = "media-$index",
        name = "IMG_$index.jpg",
        bucketId = "b1",
        folderName = "Camera",
        relativePath = "DCIM/Camera/",
        mime = "image/jpeg",
        video = false,
        size = 1024L,
        modified = 1_700_000_000L + index,
        captured = 1_700_000_000L + index,
        source = "mediastore",
        seenAt = 1_700_000_000L
    )

    private fun makeBackup(media: MediaEntry): BackupRecord = BackupRecord(
        account = account,
        mediaId = media.id,
        sha1 = "a".repeat(40),
        sha256 = "b".repeat(64),
        remoteKey = "rk-${media.id}",
        size = media.size,
        modified = media.modified,
        quality = "original",
        origin = "uploaded",
        backedAt = 1_700_000_100L
    )

    private fun makeItem(id: String, media: MediaEntry, state: String, hidden: Boolean = false): BackupItem = BackupItem(
        id = id,
        jobId = "job-1",
        account = account,
        mediaId = media.id,
        name = media.name,
        state = state,
        error = "",
        remoteKey = "",
        bytes = media.size,
        modified = media.modified,
        attempt = 0,
        hidden = hidden
    )

    @Test fun completedCountAndStatusRemainMonotonicAcrossFullEnqueuePauseRemoveAndNewCompletions() {
        val historicalCount = 250
        val mediaList = (0 until historicalCount + 5).map(::makeMedia)
        val settings = HarborSettings(account = account)
        val initialBackups = mediaList.take(historicalCount).map(::makeBackup)

        val baseline = HarborUiData(
            settings = settings,
            media = mediaList,
            backups = initialBackups,
            jobs = emptyList(),
            items = emptyList(),
            transfer = TransferProgress(),
            activeJob = ""
        )
        assertEquals(historicalCount, baseline.doneCount)
        assertEquals("uploaded", baseline.status(mediaList[0]))
        assertEquals("uploaded", baseline.status(mediaList[249]))
        assertEquals("unknown", baseline.status(mediaList[250]))

        // Full backup enqueue + active uploading + paused + failed items must not downgrade backed-up items.
        val fullItems = listOf(
            makeItem("item-0", mediaList[0], "uploading"),
            makeItem("item-1", mediaList[1], "queued"),
            makeItem("item-2", mediaList[2], "paused"),
            makeItem("item-3", mediaList[3], "failed"),
            makeItem("item-250", mediaList[250], "queued")
        )
        val duringFull = HarborUiData(
            settings = settings,
            media = mediaList,
            backups = initialBackups,
            jobs = emptyList(),
            items = fullItems,
            transfer = TransferProgress(job = "job-1", item = "item-0", name = mediaList[0].name, phase = "uploading", bytes = 512, total = 1024),
            activeJob = "job-1"
        )
        assertEquals(historicalCount, duringFull.doneCount)
        assertEquals("uploaded", duringFull.status(mediaList[0]))
        assertEquals("uploaded", duringFull.status(mediaList[1]))
        assertEquals("uploaded", duringFull.status(mediaList[2]))
        assertEquals("uploaded", duringFull.status(mediaList[3]))
        assertEquals("pending", duringFull.status(mediaList[250]))

        // Removing unfinished items (cancelled + hidden) leaves doneCount and backed-up statuses unchanged.
        val afterRemove = HarborUiData(
            settings = settings,
            media = mediaList,
            backups = initialBackups,
            jobs = emptyList(),
            items = fullItems.map { it.copy(state = "cancelled", hidden = true) },
            transfer = TransferProgress(),
            activeJob = ""
        )
        assertEquals(historicalCount, afterRemove.doneCount)
        assertEquals("uploaded", afterRemove.status(mediaList[0]))

        // Completing 5 new items increases doneCount by +5.
        val expandedBackups = initialBackups + mediaList.drop(historicalCount).map(::makeBackup)
        val afterFiveNew = HarborUiData(
            settings = settings,
            media = mediaList,
            backups = expandedBackups,
            jobs = emptyList(),
            items = emptyList(),
            transfer = TransferProgress(),
            activeJob = ""
        )
        assertEquals(historicalCount + 5, afterFiveNew.doneCount)
        assertEquals("uploaded", afterFiveNew.status(mediaList[254]))
    }
}
