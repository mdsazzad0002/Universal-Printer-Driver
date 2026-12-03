package com.dengrweb.universal_printer

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * "Add printer" in Android's print dialog (and in Settings → Printing →
 * Universal Print) lands here. The print framework has no way to create a
 * printer itself — receipt, label and A4 printers are set up in the app — so
 * this opens the app straight on its *Add printer* form and gets out of the
 * way. Declared as `android:addPrintersActivity` in `res/xml/print_service.xml`.
 */
class AddPrinterActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(
            Intent(this, MainActivity::class.java)
                .putExtra(MainActivity.EXTRA_OPEN, MainActivity.OPEN_ADD_PRINTER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        )
        finish()
    }
}
