package com.cccece.picharbor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AboutVersionTest {
    @Test
    fun formatAboutVersionIncludesNameAndCode() {
        assertEquals("2.0.3 (28)", formatAboutVersion("2.0.3", 28))
    }

    @Test
    fun formatAboutBuildMetaFormatsCommitAndDate() {
        assertEquals("ea88bb8 · 2026-12-13", formatAboutBuildMeta("ea88bb8", "2026-12-13"))
    }

    @Test
    fun formatAboutBuildMetaIsNullWhenMissing() {
        assertNull(formatAboutBuildMeta("", ""))
        assertNull(formatAboutBuildMeta("   ", "\t"))
    }
}
