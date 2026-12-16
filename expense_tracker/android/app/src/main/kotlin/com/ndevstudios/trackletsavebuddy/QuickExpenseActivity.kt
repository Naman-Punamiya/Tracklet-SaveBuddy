package com.ndevstudios.trackletsavebuddy

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Translucent dialog-style FlutterActivity launched directly from the Android
 * Home Screen Widget. Uses a dedicated cached FlutterEngine ("quickExpenseMain")
 * so repeat widget taps pop up nearly instantaneously without booting the full app.
 */
class QuickExpenseActivity : FlutterActivity() {
    companion object {
        private const val ENGINE_ID = "quick_expense_engine"
        private var initialWidgetUri: String? = null
        private var cachedBridge: HomeWidgetChannelBridge? = null
        private var activeActivity: QuickExpenseActivity? = null
    }

    private var reusedCachedEngine = false

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun getInitialRoute(): String = resolveInitialRoute(intent)

    private fun resolveInitialRoute(sourceIntent: Intent?): String {
        val widgetId = sourceIntent?.data?.getQueryParameter("widgetId")?.trim()
        return if (!widgetId.isNullOrEmpty()) {
            "/quick-expense?widgetId=$widgetId"
        } else {
            "/quick-expense"
        }
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        val cache = FlutterEngineCache.getInstance()
        val existing = cache.get(ENGINE_ID)
        if (existing != null) {
            reusedCachedEngine = true
            return existing
        }

        reusedCachedEngine = false
        val loader = FlutterInjector.instance().flutterLoader()
        if (!loader.initialized()) {
            loader.startInitialization(context.applicationContext)
            loader.ensureInitializationComplete(context.applicationContext, null)
        }

        val engine = FlutterEngine(context.applicationContext)
        engine.navigationChannel.setInitialRoute(resolveInitialRoute(intent))
        val bridge = HomeWidgetChannelBridge(
            context = context.applicationContext,
            onConsumeInitialUri = {
                val uri = initialWidgetUri
                initialWidgetUri = null
                uri
            },
            onOpenMainAppRequested = {
                val host = activeActivity
                val mainIntent = Intent(context.applicationContext, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                }
                context.applicationContext.startActivity(mainIntent)
                host?.finish()
            },
            onClosePopupRequested = {
                activeActivity?.finish()
            },
        )
        bridge.attach(engine)
        cachedBridge = bridge

        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "quickExpenseMain"),
        )
        cache.put(ENGINE_ID, engine)
        return engine
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        activeActivity = this
        initialWidgetUri = intent?.data?.toString()
        super.onCreate(savedInstanceState)
        if (reusedCachedEngine) {
            val uriStr = intent?.data?.toString() ?: "tracklet://quick-expense"
            cachedBridge?.emitClickUri(uriStr)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val uriStr = intent.data?.toString() ?: "tracklet://quick-expense"
        cachedBridge?.emitClickUri(uriStr)
    }

    override fun onDestroy() {
        if (activeActivity === this) {
            activeActivity = null
        }
        super.onDestroy()
    }
}
