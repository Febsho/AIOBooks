package me.febsho.aiobooks.kit

import kotlin.test.*

class SleepRecoveryTests {
    @Test fun automaticTimerUsesOvernightWindowAndSupportedPresets() {
        assertNull(defaultSleepMinutes("30", 21))
        assertEquals(30, defaultSleepMinutes("30", 22))
        assertEquals(60, defaultSleepMinutes("60", 0))
        assertEquals(15, defaultSleepMinutes("15", 4))
        assertNull(defaultSleepMinutes("30", 5))
        assertNull(defaultSleepMinutes("0", 22))
        assertNull(defaultSleepMinutes("20", 22))
        assertNull(defaultSleepMinutes(null, 22))
    }

    @Test fun sleepRecoveryAfterRestart() {
        val start = PlaybackLocation(0, 42.5)
        val recovery = SleepRecovery(start, PlaybackLocation(1, 30.0))
        val restored = kitJson.decodeFromString<SleepRecovery>(kitJson.encodeToString(recovery))
        val player = PlayerState(2, listOf(AudioTrack(600.0), AudioTrack(120.0)))
        assertEquals(start, restored.target(player))
        assertEquals(PlaybackLocation(0, 330.0), restored.target(player, 5))
        assertEquals(PlaybackLocation(0, 0.0), restored.target(player, 15))
        assertEquals(PlaybackLocation(1, 0.0), restored.target(PlayerState(2), 5))
    }
}
