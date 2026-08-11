package com.brutalbeats.brutal_beats

import android.Manifest
import android.bluetooth.BluetoothA2dp
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE
import android.media.AudioTrack
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.roundToInt

class MainActivity : AudioServiceActivity(), EventChannel.StreamHandler {
    private companion object {
        const val BLUETOOTH_CONNECT_PERMISSION_REQUEST = 8_421
    }

    private val methodChannelName = "com.brutalbeats.brutal_beats/audio_info"
    private val eventChannelName = "com.brutalbeats.brutal_beats/audio_output_events"
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private lateinit var audioManager: AudioManager
    private lateinit var usbManager: UsbManager

    private var eventSink: EventChannel.EventSink? = null
    private var localRouteReceiverRegistered = false
    private var bluetoothRouteReceiverRegistered = false
    private var audioDeviceCallback: AudioDeviceCallback? = null
    private val pendingBluetoothPermissionActions = mutableListOf<() -> Unit>()
    private var bluetoothPermissionRequestInFlight = false
    private var bluetoothPermissionRequestAttempted = false

    private val routeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            emitOutputInfo()
        }
    }

    private val bluetoothRouteReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            emitOutputInfo()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        usbManager = getSystemService(Context.USB_SERVICE) as UsbManager

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            methodChannelName,
        ).setMethodCallHandler(::handleMethodCall)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            eventChannelName,
        ).setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        runAfterBluetoothPermissionResolution {
            if (eventSink === events) {
                registerRouteObservers()
                emitOutputInfo()
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        unregisterRouteObservers()
    }

    override fun onDestroy() {
        unregisterRouteObservers()
        pendingBluetoothPermissionActions.clear()
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != BLUETOOTH_CONNECT_PERMISSION_REQUEST) return

        bluetoothPermissionRequestInFlight = false
        bluetoothPermissionRequestAttempted = true
        val pendingActions = pendingBluetoothPermissionActions.toList()
        pendingBluetoothPermissionActions.clear()
        pendingActions.forEach { action -> action() }
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAudioFileInfo" -> {
                val source = call.argument<String>("filePath")?.trim().orEmpty()
                if (source.isEmpty()) {
                    result.error("invalid_source", "Missing filePath", null)
                    return
                }
                runOnWorker {
                    runCatching { buildAudioFileInfo(source) }
                        .onSuccess { postResult(result, it) }
                        .onFailure {
                            postError(
                                result,
                                "audio_info_error",
                                it.message ?: "Could not read audio metadata",
                            )
                        }
                }
            }

            "getOutputDeviceInfo" -> {
                runAfterBluetoothPermissionResolution {
                    queryOutputDeviceInfo(result)
                }
            }

            "isHiResOutputSupported" -> {
                runAfterBluetoothPermissionResolution {
                    queryHiResOutputSupport(result)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun queryOutputDeviceInfo(result: MethodChannel.Result) {
        runOnWorker {
            runCatching { buildOutputDeviceInfo() }
                .onSuccess { postResult(result, it) }
                .onFailure {
                    postError(
                        result,
                        "output_info_error",
                        it.message ?: "Could not read output device info",
                    )
                }
        }
    }

    private fun queryHiResOutputSupport(result: MethodChannel.Result) {
        runOnWorker {
            val supported = runCatching {
                val info = buildOutputDeviceInfo()
                val outputRate = info["currentOutputSampleRate"] as? Int ?: 0
                val maxRate = info["maxSampleRate"] as? Int ?: 0
                val maxBits = info["maxBitDepth"] as? Int ?: 0
                outputRate >= 96_000 || maxRate >= 96_000 || maxBits >= 24
            }.getOrDefault(false)
            postResult(result, supported)
        }
    }

    private fun runAfterBluetoothPermissionResolution(action: () -> Unit) {
        if (hasBluetoothConnectPermission() || bluetoothPermissionRequestAttempted) {
            action()
            return
        }

        pendingBluetoothPermissionActions += action
        if (bluetoothPermissionRequestInFlight) return

        bluetoothPermissionRequestInFlight = true
        runCatching {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.BLUETOOTH_CONNECT),
                BLUETOOTH_CONNECT_PERMISSION_REQUEST,
            )
        }.onFailure {
            // Keep output inspection usable when a host cannot show a runtime
            // permission dialog (for example, while the Activity is stopping).
            bluetoothPermissionRequestInFlight = false
            bluetoothPermissionRequestAttempted = true
            val pendingActions = pendingBluetoothPermissionActions.toList()
            pendingBluetoothPermissionActions.clear()
            pendingActions.forEach { pendingAction -> pendingAction() }
        }
    }

    private fun hasBluetoothConnectPermission(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun registerRouteObservers() {
        if (!localRouteReceiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_HEADSET_PLUG)
                addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
                addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
            }
            ContextCompat.registerReceiver(
                this,
                routeReceiver,
                filter,
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            localRouteReceiverRegistered = true
        }

        // Bluetooth broadcasts originate from a highly privileged framework
        // app rather than the system UID, so Android requires an exported
        // runtime receiver for this one action.
        if (!bluetoothRouteReceiverRegistered && hasBluetoothConnectPermission()) {
            val filter = IntentFilter(BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED)
            ContextCompat.registerReceiver(
                this,
                bluetoothRouteReceiver,
                filter,
                ContextCompat.RECEIVER_EXPORTED,
            )
            bluetoothRouteReceiverRegistered = true
        }

        if (audioDeviceCallback == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            audioDeviceCallback =
                object : AudioDeviceCallback() {
                    override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
                        emitOutputInfo()
                    }

                    override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
                        emitOutputInfo()
                    }
                }
            audioManager.registerAudioDeviceCallback(audioDeviceCallback, mainHandler)
        }
    }

    private fun unregisterRouteObservers() {
        if (localRouteReceiverRegistered) {
            runCatching { unregisterReceiver(routeReceiver) }
            localRouteReceiverRegistered = false
        }

        if (bluetoothRouteReceiverRegistered) {
            runCatching { unregisterReceiver(bluetoothRouteReceiver) }
            bluetoothRouteReceiverRegistered = false
        }

        if (audioDeviceCallback != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            runCatching { audioManager.unregisterAudioDeviceCallback(audioDeviceCallback) }
            audioDeviceCallback = null
        }
    }

    private fun emitOutputInfo() {
        val sink = eventSink ?: return
        runOnWorker {
            val info =
                runCatching { buildOutputDeviceInfo() }
                    .getOrElse {
                        mapOf(
                            "deviceType" to "unknown",
                            "deviceName" to "Unavailable",
                            "supportsHiResOutput" to false,
                            "availabilityReason" to (it.message ?: "Output information unavailable"),
                        )
                    }
            mainHandler.post {
                if (eventSink === sink) {
                    sink.success(info)
                }
            }
        }
    }

    private fun runOnWorker(block: () -> Unit) {
        if (worker.isShutdown) return
        try {
            worker.execute(block)
        } catch (_: RejectedExecutionException) {
            // The Activity was destroyed between the shutdown check and submit.
        }
    }

    private fun buildAudioFileInfo(source: String): Map<String, Any?> {
        val localFile = resolveLocalFile(source)
        val fileHeaderInfo =
            localFile
                ?.takeIf { it.exists() }
                ?.let { file -> runCatching { parseLocalHeader(file) }.getOrDefault(emptyMap()) }
                .orEmpty()
        val extractorInfo =
            if (fileHeaderInfo.hasCoreAudioProperties()) {
                emptyMap()
            } else {
                extractTrackInfo(source)
            }
        val retrieverInfo =
            if (fileHeaderInfo.hasPlaybackProperties() || extractorInfo.hasPlaybackProperties()) {
                emptyMap()
            } else {
                extractRetrieverInfo(source)
            }
        val fileSize = localFile?.length() ?: (fileHeaderInfo["fileSizeBytes"] as? Long ?: 0L)

        val codec =
            (fileHeaderInfo["codec"] as? String)
                ?: (extractorInfo["codec"] as? String)
                ?: (retrieverInfo["codec"] as? String)
                ?: "Unknown"
        val container =
            (fileHeaderInfo["container"] as? String)
                ?: (extractorInfo["container"] as? String)
                ?: codec
        val bitDepth =
            (fileHeaderInfo["bitDepth"] as? Int)
                ?: (extractorInfo["bitDepth"] as? Int)
                ?: (retrieverInfo["bitDepth"] as? Int)
        val sampleRate =
            (fileHeaderInfo["sampleRate"] as? Int)
                ?: (extractorInfo["sampleRate"] as? Int)
                ?: (retrieverInfo["sampleRate"] as? Int)
        val channels =
            (fileHeaderInfo["channels"] as? Int)
                ?: (extractorInfo["channels"] as? Int)
                ?: (retrieverInfo["channels"] as? Int)
        val durationMs =
            (fileHeaderInfo["durationMs"] as? Int)
                ?: (extractorInfo["durationMs"] as? Int)
                ?: (retrieverInfo["durationMs"] as? Int)
        val bitrate =
            (fileHeaderInfo["bitrate"] as? Int)
                ?: (extractorInfo["bitrate"] as? Int)
                ?: (retrieverInfo["bitrate"] as? Int)
                ?: averageBitrate(fileSize, durationMs)

        val isDsd = fileHeaderInfo["isDsd"] == true
        val isMqa =
            fileHeaderInfo["isMqa"] == true ||
                localFile?.let { fileContainsAscii(it, "MQA") } == true
        val isLossless =
            fileHeaderInfo["isLossless"] == true ||
                codec.uppercase(Locale.US) in
                    setOf("FLAC", "WAV", "WAVE", "AIFF", "AIFC", "ALAC", "DSD64", "DSD128", "DSD256")
        val isHiRes =
            isDsd || ((bitDepth ?: 0) >= 24 && (sampleRate ?: 0) >= 96_000)

        return mapOf(
            "codec" to codec,
            "container" to container,
            "bitDepth" to bitDepth,
            "sampleRate" to sampleRate,
            "bitrate" to bitrate,
            "channels" to channels,
            "durationMs" to durationMs,
            "fileSizeBytes" to fileSize,
            "isHiRes" to isHiRes,
            "isLossless" to isLossless,
            "isDsd" to isDsd,
            "isMqa" to isMqa,
            "channelLayout" to channelLayout(channels),
            "dsdRateLabel" to fileHeaderInfo["dsdRateLabel"],
            "availabilityReason" to null,
        )
    }

    private fun buildOutputDeviceInfo(): Map<String, Any?> {
        val outputDevices =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
            } else {
                emptyList()
            }

        val selectedDevice = outputDevices.maxByOrNull { outputPriority(it.type) }
        val usbInfo = selectedDevice?.let { findUsbAudioDevice(it.productName?.toString()) }
        val bluetoothCodec = if (selectedDevice?.isBluetoothDevice() == true) resolveBluetoothCodec() else null

        val propertyRate = audioManager.getProperty(PROPERTY_OUTPUT_SAMPLE_RATE)?.toIntOrNull()
        val nativeRate = AudioTrack.getNativeOutputSampleRate(AudioManager.STREAM_MUSIC)
        val systemOutputRate = propertyRate ?: nativeRate.takeIf { it > 0 }
        val maxSampleRate = selectedDevice?.sampleRates?.maxOrNull() ?: systemOutputRate
        val maxBitDepth = selectedDevice?.let { maxBitDepthForDevice(it) }
        val usbClass = usbInfo?.usbAudioClass

        val supportsHiResOutput =
            (systemOutputRate ?: 0) >= 96_000 ||
                (maxSampleRate ?: 0) >= 96_000 ||
                (maxBitDepth ?: 0) >= 24

        if (selectedDevice == null) {
            return mapOf(
                "deviceType" to "unknown",
                "deviceName" to "Unavailable",
                "supportsHiResOutput" to false,
                "availabilityReason" to "No active audio output reported by the system.",
            )
        }

        return mapOf(
            "deviceType" to deviceTypeKey(selectedDevice.type),
            "deviceName" to selectedDevice.productName?.toString().orEmpty().ifEmpty { "Unknown Output" },
            "manufacturer" to usbInfo?.manufacturer,
            "maxSampleRate" to maxSampleRate,
            "maxBitDepth" to maxBitDepth,
            // AudioManager exposes the system mix/default rate, not the
            // just_audio AudioTrack's routed format. Keep the legacy map key
            // for Dart compatibility, but do not present device capability as
            // a measured current bit depth.
            "currentOutputSampleRate" to systemOutputRate,
            "currentOutputBitDepth" to null,
            "channels" to selectedDevice.channelCounts.maxOrNull(),
            "btCodec" to bluetoothCodec?.name,
            "btCodecBitrate" to bluetoothCodec?.maxBitrateKbps,
            "usbAudioClass" to usbClass,
            "transportLabel" to transportLabel(selectedDevice.type),
            "supportsHiResOutput" to supportsHiResOutput,
            "availabilityReason" to bluetoothCodec?.availabilityReason,
        )
    }

    private fun extractRetrieverInfo(source: String): Map<String, Any?> {
        val retriever = MediaMetadataRetriever()
        return try {
            setRetrieverSource(retriever, source)
            val bitrate = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull()
            val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toIntOrNull()
            val sampleRate =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_SAMPLERATE)?.toIntOrNull()
                } else {
                    null
                }
            val bitsPerSample =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITS_PER_SAMPLE)?.toIntOrNull()
                } else {
                    null
                }
            mapOf(
                "bitrate" to bitrate,
                "durationMs" to durationMs,
                "sampleRate" to sampleRate,
                "bitDepth" to bitsPerSample,
            )
        } catch (_: Exception) {
            emptyMap()
        } finally {
            retriever.release()
        }
    }

    private fun extractTrackInfo(source: String): Map<String, Any?> {
        val extractor = MediaExtractor()
        return try {
            setExtractorSource(extractor, source)
            for (index in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(index)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (!mime.startsWith("audio/")) continue
                val sampleRate =
                    if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                        format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    } else {
                        null
                    }
                val channels =
                    if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    } else {
                        null
                    }
                val bitrate =
                    if (format.containsKey(MediaFormat.KEY_BIT_RATE)) {
                        format.getInteger(MediaFormat.KEY_BIT_RATE)
                    } else {
                        null
                    }
                val durationUs =
                    if (format.containsKey(MediaFormat.KEY_DURATION)) {
                        format.getLong(MediaFormat.KEY_DURATION)
                    } else {
                        null
                    }
                val bitDepth =
                    if (
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            format.containsKey(MediaFormat.KEY_PCM_ENCODING)
                    ) {
                        pcmEncodingToBits(format.getInteger(MediaFormat.KEY_PCM_ENCODING))
                    } else {
                        null
                    }
                return mapOf(
                    "codec" to codecNameForMime(mime),
                    "container" to codecNameForMime(mime),
                    "sampleRate" to sampleRate,
                    "channels" to channels,
                    "bitrate" to bitrate,
                    "durationMs" to durationUs?.div(1000)?.toInt(),
                    "bitDepth" to bitDepth,
                )
            }
            emptyMap()
        } catch (_: Exception) {
            emptyMap()
        } finally {
            extractor.release()
        }
    }

    private fun parseLocalHeader(file: File): Map<String, Any?> {
        RandomAccessFile(file, "r").use { raf ->
            val headerLength = minOf(16L, raf.length()).toInt()
            if (headerLength < 12) return emptyMap()
            val header = ByteArray(headerLength)
            raf.readFully(header)
            return when {
                header.copyOfRange(0, 4).toAscii() == "fLaC" -> parseFlac(file, raf)
                header.copyOfRange(0, 4).toAscii() == "RIFF" &&
                    header.copyOfRange(8, 12).toAscii() == "WAVE" -> parseWav(file, raf)
                header.copyOfRange(0, 4).toAscii() == "FORM" &&
                    setOf("AIFF", "AIFC").contains(header.copyOfRange(8, 12).toAscii()) -> parseAiff(file, raf)
                header.copyOfRange(0, 4).toAscii() == "DSD " -> parseDsf(file, raf)
                header.size >= 16 &&
                    header.copyOfRange(0, 4).toAscii() == "FRM8" &&
                    header.copyOfRange(12, 16).toAscii() == "DSD " -> parseDff(file, raf)
                fileLooksLikeM4a(header) -> parseM4aFamily(file)
                else -> emptyMap()
            }
        }
    }

    private fun parseFlac(file: File, raf: RandomAccessFile): Map<String, Any?> {
        raf.seek(4)
        while (raf.filePointer < raf.length()) {
            val blockHeader = raf.readUnsignedByte()
            val isLast = blockHeader and 0x80 != 0
            val blockType = blockHeader and 0x7F
            val blockLength = readUInt24BE(raf)
            if (blockType == 0 && blockLength >= 34) {
                val block = ByteArray(blockLength)
                raf.readFully(block)
                val streamInfo = block.copyOfRange(10, 18)
                var packed = 0L
                for (byte in streamInfo) {
                    packed = (packed shl 8) or (byte.toInt().toLong() and 0xFF)
                }
                val sampleRate = ((packed shr 44) and 0xFFFFF).toInt()
                val channels = (((packed shr 41) and 0x7) + 1).toInt()
                val bitsPerSample = (((packed shr 36) and 0x1F) + 1).toInt()
                val totalSamples = packed and 0xFFFFFFFFFL
                val durationMs =
                    if (sampleRate > 0) ((totalSamples * 1000L) / sampleRate).toInt() else null
                return mapOf(
                    "codec" to "FLAC",
                    "container" to "FLAC",
                    "sampleRate" to sampleRate,
                    "channels" to channels,
                    "bitDepth" to bitsPerSample,
                    "durationMs" to durationMs,
                    "bitrate" to averageBitrate(file.length(), durationMs),
                    "fileSizeBytes" to file.length(),
                    "isLossless" to true,
                    "isDsd" to false,
                    "isMqa" to false,
                )
            } else {
                raf.seek(raf.filePointer + blockLength)
            }
            if (isLast) break
        }
        return emptyMap()
    }

    private fun parseWav(file: File, raf: RandomAccessFile): Map<String, Any?> {
        raf.seek(12)
        while (raf.filePointer + 8 <= raf.length()) {
            val chunkId = readAscii(raf, 4)
            val chunkSize = readIntLE(raf).toLong() and 0xFFFFFFFFL
            if (chunkId == "fmt " && chunkSize >= 16) {
                val formatCode = readShortLE(raf)
                val channels = readShortLE(raf)
                val sampleRate = readIntLE(raf)
                val byteRate = readIntLE(raf)
                raf.skipBytes(2)
                val bitsPerSample = readShortLE(raf)
                return mapOf(
                    "codec" to "WAV",
                    "container" to "WAV",
                    "sampleRate" to sampleRate,
                    "channels" to channels,
                    "bitDepth" to bitsPerSample,
                    "bitrate" to byteRate * 8,
                    "fileSizeBytes" to file.length(),
                    "isLossless" to (formatCode == 1 || formatCode == 3 || formatCode == 0xFFFE),
                    "isDsd" to false,
                    "isMqa" to false,
                )
            } else {
                raf.seek(raf.filePointer + chunkSize + (chunkSize and 1L))
            }
        }
        return emptyMap()
    }

    private fun parseAiff(file: File, raf: RandomAccessFile): Map<String, Any?> {
        raf.seek(8)
        val formType = readAscii(raf, 4)
        while (raf.filePointer + 8 <= raf.length()) {
            val chunkId = readAscii(raf, 4)
            val chunkSize = readIntBE(raf).toLong() and 0xFFFFFFFFL
            if (chunkId == "COMM" && chunkSize >= 18) {
                val channels = readShortBE(raf)
                val frames = readIntBE(raf).toLong() and 0xFFFFFFFFL
                val sampleBits = readShortBE(raf)
                val sampleRate = readExtended80(raf)
                if (!sampleRate.isFinite() || sampleRate <= 0 || sampleBits <= 0 || channels <= 0) {
                    return emptyMap()
                }
                val durationMs =
                    ((frames * 1000) / sampleRate).roundToInt()
                val bitrate = sampleRate.roundToInt() * sampleBits * channels
                return mapOf(
                    "codec" to formType,
                    "container" to formType,
                    "sampleRate" to sampleRate.roundToInt(),
                    "channels" to channels,
                    "bitDepth" to sampleBits,
                    "durationMs" to durationMs,
                    "bitrate" to bitrate,
                    "fileSizeBytes" to file.length(),
                    "isLossless" to true,
                    "isDsd" to false,
                    "isMqa" to false,
                )
            } else {
                raf.seek(raf.filePointer + chunkSize + (chunkSize and 1L))
            }
        }
        return emptyMap()
    }

    private fun parseDsf(file: File, raf: RandomAccessFile): Map<String, Any?> {
        raf.seek(28)
        val fmtId = readAscii(raf, 4)
        if (fmtId != "fmt ") return emptyMap()
        val chunkSize = readLongLE(raf)
        if (chunkSize < 52 || chunkSize - 12 > raf.length() - raf.filePointer) {
            return emptyMap()
        }
        raf.skipBytes(12) // format version, format id, and channel type
        val channels = readIntLE(raf)
        val sampleRate = readIntLE(raf)
        val bitOrderMarker = readIntLE(raf)
        val sampleCount = readLongLE(raf)
        if (
            channels <= 0 ||
                sampleRate <= 0 ||
                bitOrderMarker !in setOf(1, 8) ||
                sampleCount <= 0
        ) {
            return emptyMap()
        }
        val durationMs =
            ((sampleCount * 1000L) / sampleRate).toInt()
        val dsdRate = "DSD${max(1, sampleRate / 44_100)}"
        return mapOf(
            "codec" to dsdRate,
            "container" to "DSF",
            "sampleRate" to sampleRate,
            "channels" to channels,
            // DSF uses this field to identify bit ordering (MSB/LSB), while
            // the audio signal itself is always one-bit DSD.
            "bitDepth" to 1,
            "durationMs" to durationMs,
            "bitrate" to averageBitrate(file.length(), durationMs),
            "fileSizeBytes" to file.length(),
            "isLossless" to true,
            "isDsd" to true,
            "isMqa" to false,
            "dsdRateLabel" to dsdRate,
        )
    }

    private fun parseDff(file: File, raf: RandomAccessFile): Map<String, Any?> {
        raf.seek(4)
        val formSize = readLongBE(raf)
        val formEnd = checkedChunkEnd(12, formSize, raf.length()) ?: return emptyMap()
        if (formSize < 4) return emptyMap()
        raf.seek(12)
        if (readAscii(raf, 4) != "DSD ") return emptyMap()

        raf.seek(16)
        var sampleRate: Int? = null
        var channels: Int? = null
        var dataSize: Long? = null
        while (raf.filePointer + 12 <= formEnd) {
            val chunkId = readAscii(raf, 4)
            val chunkSize = readLongBE(raf)
            val contentStart = raf.filePointer
            val contentEnd = checkedChunkEnd(contentStart, chunkSize, formEnd) ?: break
            when (chunkId) {
                "PROP" -> {
                    val properties = parseDffSoundProperties(raf, contentEnd)
                    sampleRate = properties.first ?: sampleRate
                    channels = properties.second ?: channels
                }
                "DSD " -> dataSize = chunkSize
            }
            raf.seek(alignedChunkEnd(contentEnd, formEnd))
        }
        val resolvedRate = sampleRate?.takeIf { it > 0 } ?: return emptyMap()
        val resolvedChannels = channels?.takeIf { it > 0 } ?: return emptyMap()
        val durationMs =
            if (dataSize != null && resolvedRate > 0) {
                (((dataSize * 8L) / resolvedChannels) * 1000L / resolvedRate).toInt()
            } else {
                null
            }
        val dsdRate = "DSD${max(1, resolvedRate / 44_100)}"
        return mapOf(
            "codec" to dsdRate,
            "container" to "DFF",
            "sampleRate" to resolvedRate,
            "channels" to resolvedChannels,
            "bitDepth" to 1,
            "durationMs" to durationMs,
            "bitrate" to averageBitrate(file.length(), durationMs),
            "fileSizeBytes" to file.length(),
            "isLossless" to true,
            "isDsd" to true,
            "isMqa" to false,
            "dsdRateLabel" to dsdRate,
        )
    }

    private fun parseDffSoundProperties(
        raf: RandomAccessFile,
        contentEnd: Long,
    ): Pair<Int?, Int?> {
        if (raf.filePointer + 4 > contentEnd || readAscii(raf, 4) != "SND ") {
            return null to null
        }

        var sampleRate: Int? = null
        var channels: Int? = null
        while (raf.filePointer + 12 <= contentEnd) {
            val chunkId = readAscii(raf, 4)
            val chunkSize = readLongBE(raf)
            val contentStart = raf.filePointer
            val nestedEnd = checkedChunkEnd(contentStart, chunkSize, contentEnd) ?: break
            when {
                chunkId == "FS  " && chunkSize >= 4 -> sampleRate = readIntBE(raf)
                chunkId == "CHNL" && chunkSize >= 2 -> channels = readShortBE(raf)
            }
            raf.seek(alignedChunkEnd(nestedEnd, contentEnd))
        }
        return sampleRate to channels
    }

    private fun parseM4aFamily(file: File): Map<String, Any?> {
        val limit = minOf(file.length(), 512L * 1024L).toInt()
        val bytes = ByteArray(limit)
        RandomAccessFile(file, "r").use { raf -> raf.readFully(bytes) }
        val codec =
            when {
                bytes.indexOfAscii("alac") >= 0 -> "ALAC"
                bytes.indexOfAscii("mp4a") >= 0 -> "AAC"
                else -> "M4A"
            }
        return mapOf(
            "codec" to codec,
            "container" to "M4A",
            "fileSizeBytes" to file.length(),
            "isLossless" to (codec == "ALAC"),
            "isDsd" to false,
            "isMqa" to (bytes.indexOfAscii("MQA") >= 0),
        )
    }

    private fun resolveLocalFile(source: String): File? {
        val trimmed = source.trim()
        if (trimmed.isEmpty()) return null
        val uri = Uri.parse(trimmed)
        if (uri.scheme == null) return File(trimmed)
        if (uri.scheme.equals("file", ignoreCase = true)) {
            val path = uri.path?.takeIf { it.isNotEmpty() } ?: return null
            return File(path)
        }
        return null
    }

    private fun setRetrieverSource(retriever: MediaMetadataRetriever, source: String) {
        val uri = Uri.parse(source)
        when {
            uri.scheme == null -> retriever.setDataSource(source)
            uri.scheme.equals("file", ignoreCase = true) -> retriever.setDataSource(this, uri)
            uri.scheme.equals("content", ignoreCase = true) -> retriever.setDataSource(this, uri)
            uri.scheme.equals("http", ignoreCase = true) ||
                uri.scheme.equals("https", ignoreCase = true) -> retriever.setDataSource(source, HashMap())
            else -> retriever.setDataSource(source)
        }
    }

    private fun setExtractorSource(extractor: MediaExtractor, source: String) {
        val uri = Uri.parse(source)
        when {
            uri.scheme == null -> extractor.setDataSource(source)
            uri.scheme.equals("file", ignoreCase = true) ||
                uri.scheme.equals("content", ignoreCase = true) -> extractor.setDataSource(this, uri, null)
            uri.scheme.equals("http", ignoreCase = true) ||
                uri.scheme.equals("https", ignoreCase = true) -> extractor.setDataSource(source, HashMap())
            else -> extractor.setDataSource(source)
        }
    }

    private fun averageBitrate(fileSizeBytes: Long, durationMs: Int?): Int? {
        if (fileSizeBytes <= 0 || durationMs == null || durationMs <= 0) return null
        return ((fileSizeBytes * 8_000L) / durationMs).toInt()
    }

    private fun Map<String, Any?>.hasCoreAudioProperties(): Boolean {
        return (this["codec"] as? String).isNullOrEmpty().not() &&
            positiveInt("bitDepth") != null &&
            positiveInt("sampleRate") != null &&
            positiveInt("channels") != null &&
            positiveInt("durationMs") != null &&
            positiveInt("bitrate") != null
    }

    private fun Map<String, Any?>.hasPlaybackProperties(): Boolean {
        return positiveInt("sampleRate") != null &&
            positiveInt("durationMs") != null &&
            positiveInt("bitrate") != null
    }

    private fun Map<String, Any?>.positiveInt(key: String): Int? {
        return (this[key] as? Int)?.takeIf { it > 0 }
    }

    private fun checkedChunkEnd(
        contentStart: Long,
        chunkSize: Long,
        limit: Long,
    ): Long? {
        if (contentStart < 0 || chunkSize < 0 || contentStart > limit) return null
        if (chunkSize > limit - contentStart) return null
        return contentStart + chunkSize
    }

    private fun alignedChunkEnd(contentEnd: Long, limit: Long): Long {
        val aligned = if (contentEnd and 1L == 0L) contentEnd else contentEnd + 1L
        return minOf(aligned, limit)
    }

    private fun pcmEncodingToBits(encoding: Int): Int? {
        return when (encoding) {
            AudioFormat.ENCODING_PCM_8BIT -> 8
            AudioFormat.ENCODING_PCM_16BIT -> 16
            AudioFormat.ENCODING_PCM_FLOAT -> 32
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
            AudioFormat.ENCODING_PCM_32BIT -> 32
            else -> null
        }
    }

    private fun deviceTypeKey(type: Int): String {
        return when (type) {
            AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_ACCESSORY -> "usb"
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_BLE_SPEAKER -> "bluetooth"
            AudioDeviceInfo.TYPE_HDMI,
            AudioDeviceInfo.TYPE_HDMI_ARC,
            AudioDeviceInfo.TYPE_HDMI_EARC -> "hdmi"
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_WIRED_HEADSET -> "wired"
            else -> "internal"
        }
    }

    private fun transportLabel(type: Int): String {
        return when (deviceTypeKey(type)) {
            "usb" -> "USB DAC"
            "bluetooth" -> "Bluetooth DAC"
            "hdmi" -> "HDMI Audio"
            "wired" -> "Internal / Wired DAC"
            else -> "Internal DAC"
        }
    }

    private fun outputPriority(type: Int): Int {
        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                (type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                    type == AudioDeviceInfo.TYPE_BLE_SPEAKER)
        ) {
            return 420
        }
        return when (type) {
            AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_ACCESSORY -> 500
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> 420
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> 340
            AudioDeviceInfo.TYPE_HDMI,
            AudioDeviceInfo.TYPE_HDMI_ARC,
            AudioDeviceInfo.TYPE_HDMI_EARC -> 320
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> 220
            else -> 100
        }
    }

    private fun maxBitDepthForDevice(device: AudioDeviceInfo): Int? {
        val encodings = device.encodings
        if (encodings.isEmpty()) return null
        var maxBits: Int? = null
        for (encoding in encodings) {
            val bits = pcmEncodingToBits(encoding) ?: continue
            maxBits = max(maxBits ?: bits, bits)
        }
        return maxBits
    }

    private fun AudioDeviceInfo.isBluetoothDevice(): Boolean {
        if (type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP) return true
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            (type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                type == AudioDeviceInfo.TYPE_BLE_SPEAKER)
    }

    private fun codecNameForMime(mime: String): String {
        return when {
            mime.contains("flac", ignoreCase = true) -> "FLAC"
            mime.contains("wav", ignoreCase = true) || mime.contains("wave", ignoreCase = true) -> "WAV"
            mime.contains("alac", ignoreCase = true) -> "ALAC"
            mime.contains("opus", ignoreCase = true) -> "OPUS"
            mime.contains("vorbis", ignoreCase = true) -> "OGG"
            mime.contains("aac", ignoreCase = true) || mime.contains("mp4a", ignoreCase = true) -> "AAC"
            mime.contains("mpeg", ignoreCase = true) || mime.contains("mp3", ignoreCase = true) -> "MP3"
            else -> mime.substringAfter('/').uppercase(Locale.US)
        }
    }

    private fun channelLayout(channels: Int?): String? {
        return when (channels) {
            null -> null
            1 -> "Mono"
            2 -> "Stereo"
            else -> "$channels channels"
        }
    }

    private fun fileLooksLikeM4a(header: ByteArray): Boolean {
        return header.copyOfRange(4, 8).toAscii() == "ftyp"
    }

    private fun fileContainsAscii(file: File, marker: String): Boolean {
        return runCatching {
            RandomAccessFile(file, "r").use { raf ->
                val limit = minOf(raf.length(), 512L * 1024L).toInt()
                val bytes = ByteArray(limit)
                raf.readFully(bytes)
                bytes.indexOfAscii(marker) >= 0
            }
        }.getOrDefault(false)
    }

    private fun findUsbAudioDevice(deviceName: String?): UsbAudioInfo? {
        val deviceList = usbManager.deviceList.values
        if (deviceList.isEmpty()) return null

        val match =
            deviceList.firstOrNull {
                val product = it.productName.orEmpty()
                deviceName != null && product.contains(deviceName, ignoreCase = true)
            } ?: deviceList.firstOrNull { device ->
                device.interfaceCount > 0 &&
                    (0 until device.interfaceCount).any { index ->
                        device.getInterface(index).interfaceClass == UsbConstants.USB_CLASS_AUDIO
                    }
            }

        return match?.let { usb ->
            val isAudioClassTwo =
                (0 until usb.interfaceCount).any { index ->
                    val usbInterface = usb.getInterface(index)
                    usbInterface.interfaceClass == UsbConstants.USB_CLASS_AUDIO &&
                        usbInterface.interfaceSubclass == 2
                }
            UsbAudioInfo(
                manufacturer = usb.manufacturerName,
                usbAudioClass = if (isAudioClassTwo) "USB Audio Class 2.0" else "USB Audio Class",
            )
        }
    }

    private fun resolveBluetoothCodec(): BluetoothCodecDetails? {
        if (!hasBluetoothConnectPermission()) {
            return BluetoothCodecDetails(
                name = null,
                maxBitrateKbps = null,
                availabilityReason = "Bluetooth codec unavailable until BLUETOOTH_CONNECT permission is granted.",
            )
        }

        val adapter = BluetoothAdapter.getDefaultAdapter() ?: return null
        val latch = CountDownLatch(1)
        var codecDetails: BluetoothCodecDetails? = null

        val listener =
            object : BluetoothProfile.ServiceListener {
                override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                    val a2dp = proxy as? BluetoothA2dp
                    val device = try { a2dp?.connectedDevices?.firstOrNull() } catch (_: SecurityException) { null }
                    codecDetails = resolveBluetoothCodecFromProfile(a2dp, device)
                    adapter.closeProfileProxy(BluetoothProfile.A2DP, proxy)
                    latch.countDown()
                }

                override fun onServiceDisconnected(profile: Int) {
                    latch.countDown()
                }
            }

        if (!adapter.getProfileProxy(this, listener, BluetoothProfile.A2DP)) {
            return null
        }
        latch.await(600, TimeUnit.MILLISECONDS)
        return codecDetails
    }

    private fun resolveBluetoothCodecFromProfile(
        a2dp: BluetoothA2dp?,
        device: BluetoothDevice?,
    ): BluetoothCodecDetails? {
        if (a2dp == null || device == null) return null
        return runCatching {
            val method = a2dp.javaClass.getMethod("getCodecStatus", BluetoothDevice::class.java)
            val status = method.invoke(a2dp, device)
            val configMethod = status.javaClass.getMethod("getCodecConfig")
            val codecConfig = configMethod.invoke(status) ?: return null
            val codecClass = codecConfig.javaClass
            val codecType =
                codecClass.getMethod("getCodecType").invoke(codecConfig) as? Int ?: return null
            fun codecConstant(name: String): Int? =
                runCatching { codecClass.getField(name).getInt(null) }.getOrNull()
            val codecName =
                when (codecType) {
                    codecConstant("SOURCE_CODEC_TYPE_SBC") -> "SBC"
                    codecConstant("SOURCE_CODEC_TYPE_AAC") -> "AAC"
                    codecConstant("SOURCE_CODEC_TYPE_APTX") -> "aptX"
                    codecConstant("SOURCE_CODEC_TYPE_APTX_HD") -> "aptX HD"
                    codecConstant("SOURCE_CODEC_TYPE_LDAC") -> "LDAC"
                    else -> "Bluetooth"
                }
            BluetoothCodecDetails(
                name = codecName,
                maxBitrateKbps =
                    when (codecName) {
                        "SBC" -> 328
                        "AAC" -> 250
                        "aptX" -> 352
                        "aptX HD" -> 576
                        "LDAC" -> 990
                        else -> null
                    },
                availabilityReason = null,
            )
        }.getOrNull()
    }

    private fun readAscii(raf: RandomAccessFile, length: Int): String {
        val bytes = ByteArray(length)
        raf.readFully(bytes)
        return bytes.toAscii()
    }

    private fun readUInt24BE(raf: RandomAccessFile): Int {
        val a = raf.readUnsignedByte()
        val b = raf.readUnsignedByte()
        val c = raf.readUnsignedByte()
        return (a shl 16) or (b shl 8) or c
    }

    private fun readShortLE(raf: RandomAccessFile): Int {
        val bytes = ByteArray(2)
        raf.readFully(bytes)
        return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).short.toInt() and 0xFFFF
    }

    private fun readShortBE(raf: RandomAccessFile): Int {
        val bytes = ByteArray(2)
        raf.readFully(bytes)
        return ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN).short.toInt() and 0xFFFF
    }

    private fun readIntLE(raf: RandomAccessFile): Int {
        val bytes = ByteArray(4)
        raf.readFully(bytes)
        return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).int
    }

    private fun readIntBE(raf: RandomAccessFile): Int {
        val bytes = ByteArray(4)
        raf.readFully(bytes)
        return ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN).int
    }

    private fun readLongLE(raf: RandomAccessFile): Long {
        val bytes = ByteArray(8)
        raf.readFully(bytes)
        return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).long
    }

    private fun readLongBE(raf: RandomAccessFile): Long {
        val bytes = ByteArray(8)
        raf.readFully(bytes)
        return ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN).long
    }

    private fun readExtended80(raf: RandomAccessFile): Double {
        val bytes = ByteArray(10)
        raf.readFully(bytes)
        val exponentBits =
            ((bytes[0].toInt() and 0x7F) shl 8) or (bytes[1].toInt() and 0xFF)
        if (exponentBits == 0 || exponentBits == 0x7FFF) return 0.0

        var significand = 0.0
        for (index in 2 until bytes.size) {
            significand = (significand * 256.0) + (bytes[index].toInt() and 0xFF)
        }
        val sign = if (bytes[0].toInt() and 0x80 == 0) 1 else -1
        return sign * Math.scalb(significand, exponentBits - 16383 - 63)
    }

    private fun postResult(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }
}

private data class UsbAudioInfo(
    val manufacturer: String?,
    val usbAudioClass: String?,
)

private data class BluetoothCodecDetails(
    val name: String?,
    val maxBitrateKbps: Int?,
    val availabilityReason: String?,
)

private fun ByteArray.toAscii(): String {
    return String(this, Charsets.US_ASCII)
}

private fun ByteArray.indexOfAscii(value: String): Int {
    val needle = value.toByteArray(Charsets.US_ASCII)
    if (needle.isEmpty() || needle.size > size) return -1
    for (start in 0..size - needle.size) {
        var matched = true
        for (offset in needle.indices) {
            if (this[start + offset] != needle[offset]) {
                matched = false
                break
            }
        }
        if (matched) return start
    }
    return -1
}
