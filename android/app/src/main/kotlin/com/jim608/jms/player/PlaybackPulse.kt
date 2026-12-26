package com.jim608.jms.player

/**
 * Main-thread scheduling for Media3 progress. State changes always publish
 * immediately. Only a moving clock or a buffering play request needs ticks.
 */
internal class PlaybackPulse(
    private val schedule: (Runnable) -> Unit,
    private val cancel: (Runnable) -> Unit,
    private val publish: () -> Boolean,
) : Runnable {
    private var pending = false
    private var disposed = false

    fun stateChanged() {
        if (disposed) return
        val ticking = publish()
        if (disposed || pending == ticking) return
        pending = ticking
        if (pending) schedule(this) else cancel(this)
    }

    override fun run() {
        if (!pending || disposed) return
        pending = false
        stateChanged()
    }

    fun dispose() {
        disposed = true
        if (pending) cancel(this)
        pending = false
    }

    companion object {
        fun needsTicks(playing: Boolean, buffering: Boolean, playWhenReady: Boolean) =
            playing || (buffering && playWhenReady)
    }
}
