package app.onemore.player.playback

import android.media.audiofx.AudioEffect
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.LoudnessEnhancer
import android.os.Build
import android.annotation.TargetApi
import app.onemore.player.core.NightSound

interface AudioEffects {
    /** Returns false when the phone cannot do it. */
    fun setNightSound(on: Boolean): Boolean

    /** Extra gain above the system maximum, 0 switches it off. */
    fun setBoost(millibels: Int): Boolean
    fun release()
}

class PlatformAudioEffects(private val sessionId: Int) : AudioEffects {
    private var compressor: AudioEffect? = null
    private var loudness: LoudnessEnhancer? = null

    override fun setNightSound(on: Boolean): Boolean {
        if (!on) {
            runCatching { compressor?.release() }
            compressor = null
            return true
        }
        if (compressor != null) return true
        if (Build.VERSION.SDK_INT < 28 || sessionId <= 0) return false
        compressor = NightCompressor.create(sessionId)
        return compressor != null
    }

    override fun setBoost(millibels: Int): Boolean {
        if (millibels <= 0) {
            runCatching { loudness?.release() }
            loudness = null
            return true
        }
        return try {
            val effect = loudness ?: LoudnessEnhancer(sessionId).also { loudness = it }
            effect.setTargetGain(millibels)
            effect.enabled = true
            true
        } catch (e: RuntimeException) {
            false
        }
    }

    override fun release() {
        setNightSound(false)
        setBoost(0)
    }
}

/** A separate class so that older Android never loads anything that mentions DynamicsProcessing. */
@TargetApi(28)
private object NightCompressor {
    private const val CHANNELS = 2

    /** Null when this device does not have the effect. */
    fun create(sessionId: Int): AudioEffect? {
        // Devices without the effect throw assorted runtime exceptions from any of these calls.
        var effect: DynamicsProcessing? = null
        return try {
            effect = DynamicsProcessing(0, sessionId, config())
            effect.enabled = true
            effect
        } catch (e: RuntimeException) {
            runCatching { effect?.release() }
            null
        }
    }

    private fun config(): DynamicsProcessing.Config {
        val builder = DynamicsProcessing.Config.Builder(
            DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
            CHANNELS,
            /* preEqInUse = */ false, 0,
            /* mbcInUse = */ true, 1,
            /* postEqInUse = */ false, 0,
            /* limiterInUse = */ true,
        )
        val band = DynamicsProcessing.MbcBand(
            /* enabled = */ true,
            /* cutoffFrequency = */ 20_000f,
            NightSound.ATTACK_MS,
            NightSound.RELEASE_MS,
            NightSound.RATIO,
            NightSound.THRESHOLD_DB,
            NightSound.KNEE_DB,
            /* noiseGateThreshold = */ -90f,
            /* expanderRatio = */ 1f,
            /* preGain = */ 0f,
            NightSound.MAKEUP_DB,
        )
        val mbc = DynamicsProcessing.Mbc(true, true, 1)
        mbc.setBand(0, band)
        builder.setMbcAllChannelsTo(mbc)
        builder.setLimiterAllChannelsTo(
            DynamicsProcessing.Limiter(
                /* inUse = */ true,
                /* enabled = */ true,
                /* linkGroup = */ 0,
                NightSound.LIMITER_ATTACK_MS,
                NightSound.LIMITER_RELEASE_MS,
                NightSound.LIMITER_RATIO,
                NightSound.LIMITER_THRESHOLD_DB,
                /* postGain = */ 0f,
            ),
        )
        return builder.build()
    }
}
