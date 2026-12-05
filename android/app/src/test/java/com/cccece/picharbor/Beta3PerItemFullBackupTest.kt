package com.cccece.picharbor

import org.junit.Assert.*
import org.junit.Test
import java.io.File

class Beta3PerItemFullBackupTest {
    @Test fun fullBackupDoesNotSubtractBackedUpItemsWhileIncrementalDoes() {
        assertTrue(BackupEnqueuePolicy.shouldSkipBackedUp(backedUp = true, full = false))
        assertFalse(BackupEnqueuePolicy.shouldSkipBackedUp(backedUp = true, full = true))
        assertFalse(BackupEnqueuePolicy.shouldSkipBackedUp(backedUp = false, full = false))
        assertFalse(BackupEnqueuePolicy.shouldSkipBackedUp(backedUp = false, full = true))
    }

    @Test fun reconcileEntryAndDestructivePathsRemovedAcrossMobileSources() {
        val repoRoot = generateSequence(File(System.getProperty("user.dir")).canonicalFile) { it.parentFile }
            .firstOrNull { File(it, "ios/Sources").isDirectory && File(it, "android/app/src/main/java").isDirectory }
        assertNotNull("Expected mobile repository root containing ios/Sources and android/app/src/main/java", repoRoot)
        val root = repoRoot!!

        val iosForbidden = listOf("removeCompletedMarks", "reconcileCloudMarks", "CloudReconciler", "reconcile_marks")
        File(root, "ios/Sources").walkTopDown()
            .filter { it.isFile && it.extension == "swift" }
            .forEach { file ->
                val text = file.readText()
                iosForbidden.forEach { token ->
                    assertFalse("Forbidden symbol '$token' found in ${file.path}", text.contains(token))
                }
            }

        val androidRepo = File(root, "android/app/src/main/java/com/cccece/picharbor/BackupRepository.kt").readText()
        assertFalse("reconcileMarks must be removed from BackupRepository.kt", androidRepo.contains("fun reconcileMarks"))
        assertFalse("reconcile_marks must not be invoked in BackupRepository.kt", androidRepo.contains("reconcile_marks"))

        val parityScreens = File(root, "android/app/src/main/java/com/cccece/picharbor/ParityScreens.kt").readText()
        assertFalse("Settings reconcile entry must be removed from ParityScreens.kt", parityScreens.contains("SettingsRow(\"核对云端\""))
        assertFalse("ProductAction must not be used for incremental backup row", parityScreens.contains("ProductAction(\"开始增量备份\""))
        assertTrue("Incremental backup must use native SettingsRow", parityScreens.contains("SettingsRow(\"开始增量备份\""))
        assertTrue("Full backup must use native SettingsRow", parityScreens.contains("SettingsRow(\"开始全量备份\""))
    }
}
