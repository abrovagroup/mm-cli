package com.abrovagroup.mmcli

import android.content.Intent
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Network
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat

object BuildInfo {
    var version = ""
}

/**
 * MM CLI pro Android: terminál Macu v telefonu (stejný server a protokol jako aplikace pro iPhone).
 * Propojení s Macem přijde při instalaci záměrem s extra `mmcli_setup` (android/scripts/install-usb.sh).
 */
class MainActivity : ComponentActivity() {
    private lateinit var state: AppState
    private val main = Handler(Looper.getMainLooper())
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(SystemBarStyle.dark(android.graphics.Color.TRANSPARENT), SystemBarStyle.dark(android.graphics.Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
        BuildInfo.version = runCatching { packageManager.getPackageInfo(packageName, 0).versionName }.getOrNull() ?: ""
        state = AppState(applicationContext, Store(applicationContext))
        state.systemDark = isSystemDark()
        state.start()
        handleSetup(intent)
        setContent { App(state) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleSetup(intent)
    }

    private fun handleSetup(intent: Intent?) {
        val link = intent?.getStringExtra("mmcli_setup") ?: return
        intent.removeExtra("mmcli_setup")
        MacConfig.parse(link)?.let(state::offerSetup)
    }

    override fun onStart() {
        super.onStart()
        state.setActive(true)
        val connectivity = getSystemService(ConnectivityManager::class.java)
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post { state.networkAvailable() }
            }
        }
        runCatching { connectivity.registerDefaultNetworkCallback(callback) }
        networkCallback = callback
    }

    override fun onStop() {
        super.onStop()
        state.setActive(false)
        networkCallback?.let { runCatching { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(it) } }
        networkCallback = null
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        state.systemDark = isSystemDark()
    }

    private fun isSystemDark() =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    @Composable
    private fun App(state: AppState) {
        val dark = state.dark
        LaunchedEffect(dark) {
            WindowCompat.getInsetsController(window, window.decorView).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
        LaunchedEffect(state.config != null) {
            if (state.config == null || state.store.tipsShown >= 3) return@LaunchedEffect
            state.store.tipsShown += 1
            kotlinx.coroutines.delay(1500)
            state.toast = ToastData("Tip: relace přepínáš tahem po liště", "Nahoru přehled, podržením nabídka.",
                state.palette().accent, "Gesta", onTap = { state.sheet = Sheet.GESTURES }, seconds = 8)
        }
        Box(Modifier.fillMaxSize()) {
            if (state.config == null) {
                val palette = state.palette()
                AtmosphereBackground(Tone.ruby, null, 0f, dark)
                Text(
                    "Aplikace ještě není propojená s Macem. Na Macu spusť ve složce mm-cli příkaz android/scripts/install-usb.sh s telefonem připojeným kabelem.",
                    color = palette.secondary, fontSize = 16.sp, textAlign = TextAlign.Center,
                    modifier = Modifier.align(Alignment.Center).padding(32.dp),
                )
                Dialogs(state)
            } else {
                MainScreen(state)
                Sheets(state)
            }
        }
    }
}
