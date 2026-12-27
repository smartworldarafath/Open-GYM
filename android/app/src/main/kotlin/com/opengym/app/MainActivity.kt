package com.opengym.app

import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.provider.Settings
import android.view.InputDevice
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceView
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowManager
import androidx.wear.ambient.AmbientLifecycleObserver
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private var pendingSound: MethodChannel.Result? = null
    private var incomingChannel: MethodChannel? = null
    private var rotaryChannel: MethodChannel? = null
    private var openChannel: MethodChannel? = null
    private var screenChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableMaxRefreshRate()
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_WATCH)) return
        runCatching {
            lifecycle.addObserver(
                AmbientLifecycleObserver(
                    this,
                    object : AmbientLifecycleObserver.AmbientLifecycleCallback {
                        override fun onEnterAmbient(ambientDetails: AmbientLifecycleObserver.AmbientDetails) {
                            screenChannel?.invokeMethod("ambient", true)
                        }

                        override fun onExitAmbient() {
                            screenChannel?.invokeMethod("ambient", false)
                        }
                    },
                ),
            )
        }
    }

    private var reused = false
    private var keepEngine = false

    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        val e = kept ?: return null
        kept = null
        reused = true
        return e
    }

    override fun shouldDestroyEngineWithHost(): Boolean = !keepEngine

    override fun getFlutterShellArgs(): FlutterShellArgs {
        val args = super.getFlutterShellArgs()
        GraphicsMode.starting(this)
        if (GraphicsMode.compat(this)) args.add(GraphicsMode.DISABLE_IMPELLER)
        return args
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "gymmane/graphics").setMethodCallHandler { call, result ->
            when (call.method) {
                "state" -> result.success(
                    mapOf("compat" to GraphicsMode.compat(this), "detected" to GraphicsMode.detected(this)),
                )
                "ready" -> {
                    GraphicsMode.ready(this)
                    result.success(null)
                }
                "set" -> {
                    result.success(null)
                    val on = call.argument<Boolean>("compat") ?: false
                    window.decorView.postDelayed({ GraphicsMode.setAndRestart(this, on) }, 150)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "gymmane/haptics").setMethodCallHandler { call, result ->
            if (call.method != "buzz") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            buzz()
            result.success(null)
        }

        MethodChannel(messenger, "gymmane/app_icon").setMethodCallHandler { call, result ->
            when (call.method) {
                "setIcon" -> {
                    val iconName = call.argument<String>("icon") ?: "default"
                    try {
                        val pkg = packageName
                        val aliases = mapOf(
                            "default" to "$pkg.MainActivity",
                            "ic_1" to "$pkg.MainActivityAlias1",
                            "ic_2" to "$pkg.MainActivityAlias2",
                            "ic_3" to "$pkg.MainActivityAlias3",
                            "ic_4" to "$pkg.MainActivityAlias4",
                            "ic_5" to "$pkg.MainActivityAlias5",
                            "ic_6" to "$pkg.MainActivityAlias6",
                            "ic_7" to "$pkg.MainActivityAlias7",
                            "ic_8" to "$pkg.MainActivityAlias8"
                        )
                        val targetComponent = aliases[iconName] ?: "$pkg.MainActivity"

                        packageManager.setComponentEnabledSetting(
                            ComponentName(pkg, targetComponent),
                            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                            PackageManager.DONT_KILL_APP
                        )

                        for ((_, comp) in aliases) {
                            if (comp != targetComponent) {
                                packageManager.setComponentEnabledSetting(
                                    ComponentName(pkg, comp),
                                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                    PackageManager.DONT_KILL_APP
                                )
                            }
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SET_ICON_FAILED", e.message, null)
                    }
                }
                "getIcon" -> {
                    try {
                        val pkg = packageName
                        val aliases = mapOf(
                            "$pkg.MainActivityAlias1" to "ic_1",
                            "$pkg.MainActivityAlias2" to "ic_2",
                            "$pkg.MainActivityAlias3" to "ic_3",
                            "$pkg.MainActivityAlias4" to "ic_4",
                            "$pkg.MainActivityAlias5" to "ic_5",
                            "$pkg.MainActivityAlias6" to "ic_6",
                            "$pkg.MainActivityAlias7" to "ic_7",
                            "$pkg.MainActivityAlias8" to "ic_8"
                        )
                        var current = "default"
                        for ((comp, name) in aliases) {
                            val state = packageManager.getComponentEnabledSetting(ComponentName(pkg, comp))
                            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                                current = name
                                break
                            }
                        }
                        result.success(current)
                    } catch (e: Exception) {
                        result.success("default")
                    }
                }
                else -> result.notImplemented()
            }
        }

        val incoming = MethodChannel(messenger, "gymmane/incoming")
        incoming.setMethodCallHandler { call, result ->
            if (call.method != "take") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            result.success(takeIncoming(intent))
        }
        incomingChannel = incoming

        MethodChannel(messenger, "gymmane/gallery").setMethodCallHandler { call, result ->
            if (call.method != "savePng") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.argument<ByteArray>("bytes")
            val name = call.argument<String>("name") ?: "gymmane.png"
            if (bytes == null) {
                result.error("no-bytes", "missing image", null)
                return@setMethodCallHandler
            }
            try {
                result.success(savePng(bytes, name))
            } catch (e: Exception) {
                result.error("save-failed", e.message, null)
            }
        }

        MethodChannel(messenger, "gymmane/installer").setMethodCallHandler { call, result ->
            if (call.method != "install") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            if (path == null) {
                result.error("no-path", "missing file path", null)
                return@setMethodCallHandler
            }
            try {
                installApk(path)
                result.success(true)
            } catch (e: Exception) {
                result.error("install-failed", e.message, null)
            }
        }

        val screen = MethodChannel(messenger, "gymmane/screen")
        screenChannel = screen
        screen.setMethodCallHandler { call, result ->
            val on = call.argument<Boolean>("on") ?: false
            when (call.method) {
                "keepOn" -> {
                    keepScreenOn = on
                    applyWindow()
                    result.success(null)
                }
                "bright" -> {
                    brightness = if (on) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    applyWindow()
                    result.success(null)
                }
                "dim" -> {
                    brightness = if (on) 0.02f else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    applyWindow()
                    result.success(null)
                }
                "ongoing" -> {
                    if (on) WearOngoing.start(this, call.argument<String>("title") ?: "GymMane") else WearOngoing.stop(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        rotaryChannel = MethodChannel(messenger, "gymmane/rotary")

        val open = MethodChannel(messenger, "gymmane/open")
        open.setMethodCallHandler { call, result ->
            if (call.method != "take") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            result.success(takeOpen(intent))
        }
        openChannel = open

        val app = applicationContext
        for (notifier in LiveNotifier.all) {
            val live = MethodChannel(messenger, notifier.dartChannel)
            live.setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        val args = call.arguments as? Map<*, *>
                        if (args != null) notifier.update(app, args)
                        result.success(null)
                    }
                    "end" -> {
                        notifier.cancel(app)
                        result.success(null)
                        releaseKept(flutterEngine)
                    }
                    "takePending" -> result.success(notifier.takePending(app))
                    else -> result.notImplemented()
                }
            }
            notifier.dart = live
        }

        MethodChannel(messenger, "gymmane/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "isWatch" -> result.success(packageManager.hasSystemFeature(PackageManager.FEATURE_WATCH))
                "pickSound" -> pickSound(call.argument<String>("current"), result)
                "isLowEnd" -> {
                    val am = getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
                    val info = android.app.ActivityManager.MemoryInfo()
                    am.getMemoryInfo(info)
                    result.success(am.isLowRamDevice || info.totalMem < 3_500_000_000L)
                }
                "headphones" -> result.success(headphonesConnected())
                "openApp" -> {
                    val target = call.argument<String>("package")
                    val launch = target?.let { packageManager.getLaunchIntentForPackage(it) }
                    if (launch == null) {
                        result.success(false)
                    } else {
                        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        result.success(runCatching { startActivity(launch) }.isSuccess)
                    }
                }
                "maxRefresh" -> result.success(maxRefreshRate())
                "setHighRefresh" -> {
                    highRefresh = call.argument<Boolean>("on") ?: false
                    setHighRefresh(highRefresh)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "gymmane/display").setMethodCallHandler { call, result ->
            when (call.method) {
                "setMaxRefreshRate" -> {
                    enableMaxRefreshRate()
                    result.success(true)
                }
                "getRefreshRate" -> {
                    val rate = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        display?.refreshRate ?: 60f
                    } else {
                        @Suppress("DEPRECATION")
                        windowManager.defaultDisplay?.refreshRate ?: 60f
                    }
                    result.success(rate.toDouble())
                }
                "getSupportedRefreshRates" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val disp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else @Suppress("DEPRECATION") windowManager.defaultDisplay
                        val rates = disp?.supportedModes?.map { it.refreshRate.toDouble() }?.distinct()?.sorted() ?: listOf(60.0)
                        result.success(rates)
                    } else {
                        result.success(listOf(60.0))
                    }
                }
                else -> result.notImplemented()
            }
        }

        HealthBridge.attach(this, MethodChannel(messenger, HealthBridge.CHANNEL))
        LibrePodsBridge.attach(this, MethodChannel(messenger, LibrePodsBridge.CHANNEL))
        BackupBridge.attach(this, MethodChannel(messenger, BackupBridge.CHANNEL))
        SoundBridge.attach(this, MethodChannel(messenger, SoundBridge.CHANNEL))
        AppIconBridge.attach(this, MethodChannel(messenger, AppIconBridge.CHANNEL))
        NfcBridge.attach(this, MethodChannel(messenger, NfcBridge.CHANNEL))
        VoiceBridge.attach(this, MethodChannel(messenger, VoiceBridge.CHANNEL))
        WearSurfaces.attach(this, MethodChannel(messenger, WearSurfaces.CHANNEL))
        WatchLinkBridge.attach(this, MethodChannel(messenger, WatchLinkBridge.CHANNEL))
        QuickTiles.attach(this, MethodChannel(messenger, QuickTiles.CHANNEL))
        VideoBridge.attach(this, MethodChannel(messenger, VideoBridge.CHANNEL))
        StoryBridge.attach(this, MethodChannel(messenger, StoryBridge.CHANNEL))
        ShakeBridge.attach(this, MethodChannel(messenger, ShakeBridge.CHANNEL))
        HeartBridge.attach(this, MethodChannel(messenger, HeartBridge.CHANNEL))
        StrapBridge.attach(this, MethodChannel(messenger, StrapBridge.CHANNEL))

        if (reused) {
            applyWindow()
            if (highRefresh) setHighRefresh(true)
            deliver(intent)
        }
    }

    private fun applyWindow() {
        if (keepScreenOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        val params = window.attributes
        params.screenBrightness = brightness
        window.attributes = params
    }

    private fun currentDisplay(): android.view.Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else @Suppress("DEPRECATION") windowManager.defaultDisplay

    private fun headphonesConnected(): Boolean {
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
            am.getDevices(android.media.AudioManager.GET_DEVICES_OUTPUTS).any {
                when (it.type) {
                    android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET,
                    android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                    android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                    android.media.AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                    android.media.AudioDeviceInfo.TYPE_USB_HEADSET,
                    android.media.AudioDeviceInfo.TYPE_HEARING_AID -> true
                    else -> Build.VERSION.SDK_INT >= 31 && it.type == android.media.AudioDeviceInfo.TYPE_BLE_HEADSET
                }
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun maxRefreshRate(): Double {
        val d = currentDisplay() ?: return 60.0
        return d.supportedModes.maxOfOrNull { it.refreshRate.toDouble() } ?: d.refreshRate.toDouble()
    }

    private fun setHighRefresh(on: Boolean) {
        val d = currentDisplay() ?: return
        val params = window.attributes
        val targetRate: Float
        if (on) {
            val now = d.mode
            val best = d.supportedModes
                .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }
                .maxByOrNull { it.refreshRate } ?: return
            params.preferredDisplayModeId = best.modeId
            params.preferredRefreshRate = best.refreshRate
            targetRate = best.refreshRate
        } else {
            params.preferredDisplayModeId = 0
            params.preferredRefreshRate = 0f
            targetRate = 0f
        }
        window.attributes = params
        if (Build.VERSION.SDK_INT >= 35) {
            runCatching { window.setFrameRatePowerSavingsBalanced(!on) }
        }
        applySurfaceFrameRate(targetRate)
        window.decorView.post { applySurfaceFrameRate(targetRate) }
    }

    @Deprecated("Deprecated in Java")
    private fun pickSound(current: String?, result: MethodChannel.Result) {
        pendingSound?.success(null)
        pendingSound = result
        val intent = Intent(android.media.RingtoneManager.ACTION_RINGTONE_PICKER).apply {
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_TYPE, android.media.RingtoneManager.TYPE_NOTIFICATION)
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, false)
            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
            if (!current.isNullOrEmpty()) {
                putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, Uri.parse(current))
            }
        }
        try {
            startActivityForResult(intent, SOUND_REQUEST)
        } catch (_: Exception) {
            pendingSound = null
            result.success(null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == SOUND_REQUEST) {
            val result = pendingSound
            pendingSound = null
            val uri: Uri? = if (resultCode == RESULT_OK && data != null) {
                if (Build.VERSION.SDK_INT >= 33) {
                    data.getParcelableExtra(android.media.RingtoneManager.EXTRA_RINGTONE_PICKED_URI, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    data.getParcelableExtra(android.media.RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
                }
            } else null
            if (uri == null) {
                result?.success(null)
            } else {
                val name = try {
                    android.media.RingtoneManager.getRingtone(this, uri)?.getTitle(this)
                } catch (_: Exception) {
                    null
                }
                result?.success(mapOf("uri" to uri.toString(), "name" to (name ?: "")))
            }
            return
        }
        if (BackupBridge.onActivityResult(this, requestCode, resultCode, data)) return
        if (StrapBridge.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onResume() {
        super.onResume()
        enableMaxRefreshRate()
        if (keepScreenOn) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        NfcBridge.resume(this)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            enableMaxRefreshRate()
        }
    }

    private fun findSurfaceView(root: View?): SurfaceView? {
        if (root == null) return null
        if (root is SurfaceView) return root
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) {
                val found = findSurfaceView(root.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    private fun applySurfaceFrameRate(rate: Float) {
        if (Build.VERSION.SDK_INT >= 35) {
            runCatching { window.decorView.setRequestedFrameRate(if (rate > 0f) rate else View.REQUESTED_FRAME_RATE_CATEGORY_DEFAULT) }
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val sv = findSurfaceView(window.decorView) ?: return
        if (Build.VERSION.SDK_INT >= 35) {
            runCatching { sv.setRequestedFrameRate(if (rate > 0f) rate else View.REQUESTED_FRAME_RATE_CATEGORY_DEFAULT) }
        }
        val surface = sv.holder?.surface ?: return
        if (!surface.isValid) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                surface.setFrameRate(
                    rate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ALWAYS,
                )
            } else {
                surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            }
        } catch (_: Exception) {
        }
    }

    private fun enableMaxRefreshRate() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val disp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    display
                } else {
                    @Suppress("DEPRECATION")
                    windowManager.defaultDisplay
                } ?: return

                val modes = disp.supportedModes
                if (!modes.isNullOrEmpty()) {
                    val currentMode = disp.mode
                    val highestRefreshRate = modes.maxOf { it.refreshRate }
                    val bestMode = modes
                        .filter { it.refreshRate >= highestRefreshRate - 0.5f }
                        .firstOrNull { it.physicalWidth == currentMode.physicalWidth && it.physicalHeight == currentMode.physicalHeight }
                        ?: modes.maxByOrNull { it.refreshRate }

                    if (bestMode != null) {
                        val params = window.attributes
                        if (params.preferredDisplayModeId != bestMode.modeId || params.preferredRefreshRate != bestMode.refreshRate) {
                            params.preferredDisplayModeId = bestMode.modeId
                            params.preferredRefreshRate = bestMode.refreshRate
                            window.attributes = params
                        }
                        if (Build.VERSION.SDK_INT >= 35) {
                            runCatching { window.setFrameRatePowerSavingsBalanced(false) }
                        }
                        applySurfaceFrameRate(bestMode.refreshRate)
                        window.decorView.post { applySurfaceFrameRate(bestMode.refreshRate) }
                        window.decorView.postDelayed({ applySurfaceFrameRate(bestMode.refreshRate) }, 250)
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (HealthBridge.onPermissionResult(requestCode, grantResults)) return
        if (WatchLinkBridge.onPermissionResult(requestCode, grantResults)) return
        if (HeartBridge.onPermissionResult(requestCode, grantResults)) return
        if (StrapBridge.onPermissionResult(requestCode, grantResults)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        val channel = rotaryChannel
        if (channel != null &&
            event.action == MotionEvent.ACTION_SCROLL &&
            event.isFromSource(InputDevice.SOURCE_ROTARY_ENCODER)
        ) {
            val factor = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ViewConfiguration.get(this).scaledVerticalScrollFactor
            } else {
                64f
            }
            channel.invokeMethod("scroll", (-event.getAxisValue(MotionEvent.AXIS_SCROLL) * factor).toDouble())
            return true
        }
        return super.dispatchGenericMotionEvent(event)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        rotaryChannel = null
        openChannel = null
        NfcBridge.detach(this)
        WatchLinkBridge.detach()
        HealthBridge.channel = null
        keepEngine = LiveNotifier.anyActive
        if (keepEngine) kept = flutterEngine else LiveNotifier.all.forEach { it.dart = null }
        if (isFinishing) WearOngoing.stop(this)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        deliver(intent)
    }

    private fun deliver(intent: Intent) {
        val open = takeOpen(intent)
        if (open != null) {
            openChannel?.invokeMethod("open", open)
            return
        }
        if (HealthBridge.takeUsage(intent)) {
            HealthBridge.channel?.invokeMethod("usage", null)
            return
        }
        val text = takeIncoming(intent) ?: return
        incomingChannel?.invokeMethod("incoming", text)
    }

    override fun onPause() {
        NfcBridge.pause(this)
        super.onPause()
    }

    private fun takeOpen(intent: Intent?): String? {
        if (NfcBridge.isToday(intent)) return "nfc/today"
        val route = intent?.getStringExtra(OPEN_EXTRA) ?: return null
        intent.removeExtra(OPEN_EXTRA)
        return route
    }

    private fun takeIncoming(intent: Intent?): String? {
        if (intent == null || intent.action == Intent.ACTION_VIEW_PERMISSION_USAGE) return null
        if (intent.action == android.nfc.NfcAdapter.ACTION_NDEF_DISCOVERED) return null
        val text = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data?.let { readText(it) }
            Intent.ACTION_SEND -> streamOf(intent)?.let { readText(it) }
                ?: intent.getStringExtra(Intent.EXTRA_TEXT)
            else -> null
        }
        intent.action = Intent.ACTION_MAIN
        intent.data = null
        return text
    }

    @Suppress("DEPRECATION")
    private fun streamOf(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }

    private fun readText(uri: Uri): String? = try {
        contentResolver.openInputStream(uri)?.use { stream ->
            val bytes = stream.readBytes()
            if (bytes.size > 2_000_000) null else String(bytes, Charsets.UTF_8)
        }
    } catch (e: Exception) {
        null
    }

    @Suppress("DEPRECATION")
    private fun buzz() {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        val pattern = longArrayOf(0, 350, 180, 350, 180, 600)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
        } else {
            vibrator.vibrate(pattern, -1)
        }
    }

    private fun savePng(bytes: ByteArray, name: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Open-GYM")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: return false
            resolver.openOutputStream(uri)?.use { it.write(bytes) } ?: return false
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return true
        }

        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
            "Open-GYM",
        )
        if (!dir.exists() && !dir.mkdirs()) return false
        val file = File(dir, name)
        FileOutputStream(file).use { it.write(bytes) }
        MediaStore.Images.Media.insertImage(contentResolver, file.absolutePath, name, null)
        return true
    }

    private fun installApk(path: String) {
        val file = File(path)
        if (!file.exists()) throw Exception("APK file not found: $path")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            val settingsIntent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                data = Uri.parse("package:$packageName")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            startActivity(settingsIntent)
            return
        }

        val uri: Uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            androidx.core.content.FileProvider.getUriForFile(this, "${packageName}.fileprovider", file)
        } else {
            Uri.fromFile(file)
        }
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION
        }
        startActivity(intent)
    }

    companion object {
        private const val SOUND_REQUEST = 7311
        private const val RELEASE_GRACE_MS = 3000L

        private var kept: FlutterEngine? = null
        private var keepScreenOn = false
        private var brightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        private var highRefresh = false

        private fun releaseKept(engine: FlutterEngine) {
            Handler(Looper.getMainLooper()).postDelayed({
                if (kept === engine && !LiveNotifier.anyActive) {
                    kept = null
                    LiveNotifier.all.forEach { it.dart = null }
                    engine.destroy()
                }
            }, RELEASE_GRACE_MS)
        }
    }
}
