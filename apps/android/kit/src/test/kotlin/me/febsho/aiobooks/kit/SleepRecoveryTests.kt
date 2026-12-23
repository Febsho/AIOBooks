package me.febsho.aiobooks.kit

import kotlin.test.*

class SleepRecoveryTests {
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
