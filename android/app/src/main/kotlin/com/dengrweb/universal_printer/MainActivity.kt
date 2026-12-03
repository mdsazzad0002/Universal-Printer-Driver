package com.dengrweb.universal_printer

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** The UI. It borrows the shared [PrintEngine] instead of owning one. */
class MainActivity : FlutterActivity() {

    companion object {
        /** Screen the app should open on, see [AddPrinterActivity]. */
        const val EXTRA_OPEN = "com.dengrweb.universal_printer.extra.OPEN"
        const val OPEN_ADD_PRINTER = "add_printer"
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = PrintEngine.obtain(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        PrintEngine.attach(this)
        super.onCreate(savedInstanceState)
        // Started before, but stopped by the system or an update.
        if (PrintForegroundService.isEnabled(this) && !PrintForegroundService.isRunning) {
            PrintForegroundService.start(this)
        }
        openRequestedScreen(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openRequestedScreen(intent)
    }

    /**
     * Asks Dart to open a screen the system sent us to ("Add printer" in the
     * print dialog). Queued until Dart is up, so a cold start works too.
     */
    private fun openRequestedScreen(intent: Intent?) {
        val screen = intent?.getStringExtra(EXTRA_OPEN) ?: return
        intent.removeExtra(EXTRA_OPEN)
        PrintEngine.host?.request("openScreen", mapOf("screen" to screen)) {}
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        PrintEngine.bluetooth?.onPermissionResult(requestCode, grantResults)
        PrintEngine.host?.onPermissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        super.onDestroy()
        PrintEngine.detach(this)
        // Without the background service the app stops with its UI, as before.
        if (!isChangingConfigurations && !PrintForegroundService.isRunning) PrintEngine.destroy()
    }
}
