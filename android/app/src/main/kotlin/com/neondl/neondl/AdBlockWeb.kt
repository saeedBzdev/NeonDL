package com.neondl.neondl

import android.graphics.Bitmap
import android.net.Uri
import android.net.http.SslError
import android.os.Build
import android.os.Message
import android.util.Log
import android.view.KeyEvent
import android.view.View
import android.webkit.ClientCertRequest
import android.webkit.ConsoleMessage
import android.webkit.GeolocationPermissions
import android.webkit.HttpAuthHandler
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.webviewflutter.WebChromeClientProxyApi
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import java.io.ByteArrayInputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * v1.9 — ad blocking + desktop mode for the built-in browser's WebViews.
 *
 * webview_flutter has no API for sub-resource requests, so the native
 * WebView of each tab (found by its identifier through the plugin's public
 * [WebViewFlutterAndroidExternalApi]) gets a delegating [WebViewClient] that
 * answers requests to listed ad hosts with an empty response in
 * shouldInterceptRequest, and a delegating chrome client that refuses
 * pop-up windows opened without a user gesture. Every other callback goes to
 * the plugin's own clients unchanged, so navigation, progress, downloads and
 * file pickers keep working. Needs Android 8.0+ (getWebViewClient); older
 * versions keep the Dart-side blocking (pop-ups / redirects to ad hosts).
 *
 * v1.9.1 — crash fix. webview_flutter_android 4.x's WebView
 * (WebViewProxyApi.WebViewPlatformView) overrides setWebChromeClient and throws
 * `AssertionError("Client must be a SecureWebChromeClient.")` for any other
 * client. 1.9.0 installed a plain WebChromeClient wrapper, and an Error is not
 * an Exception, so the app died as soon as the browser opened a tab. Now:
 *  - the pop-up filter extends the plugin's SecureWebChromeClient and is only
 *    installed when the current client is one (feature-detected);
 *  - every hook runs inside `catch (Throwable)`; on any failure the plugin's
 *    original clients are put back and the browser works without blocking;
 *  - the filter is installed only when AdBlock is turned on (off by default).
 *
 * Same matching rules as lib/core/adblock.dart: a host or a parent domain in
 * the list, never first-party (same site as the page).
 */
object AdBlockWeb {
    private const val TAG = "NeonDL.AdBlock"
    @Volatile private var hosts: Set<String> = emptySet()
    private val counts = ConcurrentHashMap<Long, AtomicInteger>()
    private val clients = ConcurrentHashMap<Long, BlockingClient>()

    fun setHosts(list: List<String>) { hosts = HashSet(list.map { it.lowercase() }) }

    fun hostCount(): Int = hosts.size

    fun count(id: Long): Int = counts[id]?.get() ?: 0
    fun reset(id: Long) { counts[id]?.set(0) }
    fun detach(id: Long) { counts.remove(id); clients.remove(id) }
    private fun bump(id: Long) { counts.getOrPut(id) { AtomicInteger() }.incrementAndGet() }

    private val secondLevel = setOf("co", "com", "net", "org", "gov", "ac", "edu", "ne", "or", "go", "sch", "id")

    fun siteOf(host: String): String {
        val l = host.lowercase().split('.').filter { it.isNotEmpty() }
        if (l.size <= 2) return l.joinToString(".")
        val tld = l.last(); val sld = l[l.size - 2]
        return if (tld.length == 2 && sld in secondLevel) l.takeLast(3).joinToString(".") else l.takeLast(2).joinToString(".")
    }

    fun blockedHost(host: String): Boolean {
        val set = hosts
        if (set.isEmpty()) return false
        var h = host.lowercase().trimEnd('.')
        while (h.contains('.')) {
            if (set.contains(h)) return true
            h = h.substring(h.indexOf('.') + 1)
        }
        return false
    }

    fun shouldBlock(url: Uri?, pageHost: String): Boolean {
        if (url == null) return false
        val scheme = url.scheme ?: return false
        if (scheme != "http" && scheme != "https") return false
        val host = url.host ?: return false
        if (pageHost.isNotEmpty() && siteOf(host) == siteOf(pageHost)) return false
        return blockedHost(host)
    }

    @Suppress("DEPRECATION")
    private fun webView(engine: FlutterEngine, id: Long): WebView? =
        try { WebViewFlutterAndroidExternalApi.getWebView(engine, id) } catch (_: Throwable) { null }

    /**
     * Installs (or updates) the blocking clients on tab [id]. Returns true
     * when native blocking is active for it. Never throws: on any failure the
     * WebView keeps (or gets back) the plugin's own clients.
     */
    fun attach(engine: FlutterEngine, id: Long, enabled: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val wv = webView(engine, id) ?: return false
        val origClient: WebViewClient
        val origChrome: WebChromeClient?
        try {
            origClient = wv.webViewClient
            origChrome = wv.webChromeClient
        } catch (t: Throwable) {
            Log.w(TAG, "attach: cannot read the WebView clients, ad filter off", t)
            return false
        }
        val existing = origClient as? BlockingClient
        if (existing == null && !enabled) return false // nothing installed, nothing to turn off
        val bc: BlockingClient
        try {
            bc = existing ?: BlockingClient(origClient, id).also { wv.webViewClient = it }
            bc.enabled = enabled
            clients[id] = bc
        } catch (t: Throwable) {
            Log.w(TAG, "attach: WebViewClient hook failed, ad filter off", t)
            clients.remove(id)
            try { if (wv.webViewClient !== origClient) wv.webViewClient = origClient } catch (_: Throwable) {}
            return false
        }
        // Pop-up filter: optional. The plugin's WebView only accepts its own
        // SecureWebChromeClient type, so wrap only when that is what it has.
        try {
            when (origChrome) {
                is BlockingChrome -> origChrome.client = bc
                is WebChromeClientProxyApi.SecureWebChromeClient -> wv.webChromeClient = BlockingChrome(origChrome, bc)
                else -> Log.i(TAG, "attach: unknown WebChromeClient ${origChrome?.javaClass?.name}, pop-up filter off")
            }
        } catch (t: Throwable) {
            Log.w(TAG, "attach: WebChromeClient hook failed, pop-up filter off", t)
            try { if (origChrome != null) wv.webChromeClient = origChrome } catch (_: Throwable) {}
        }
        return true
    }

    /** Desktop mode: wide viewport + zoomed-out overview, like a desktop browser. */
    fun setDesktop(engine: FlutterEngine, id: Long, desktop: Boolean): Boolean = try {
        val wv = webView(engine, id)
        if (wv == null) false else {
            wv.settings.useWideViewPort = desktop
            wv.settings.loadWithOverviewMode = true
            true
        }
    } catch (t: Throwable) {
        Log.w(TAG, "setDesktop failed", t)
        false
    }

    /** Forwards everything to the plugin's client; blocks ad sub-resources. */
    class BlockingClient(private val inner: WebViewClient, val id: Long) : WebViewClient() {
        @Volatile var enabled = true
        @Volatile var pageHost = ""

        private val empty get() = WebResourceResponse("text/plain", "utf-8", 403, "Blocked", emptyMap(), ByteArrayInputStream(ByteArray(0)))

        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
            try {
                if (enabled && !request.isForMainFrame && shouldBlock(request.url, pageHost)) {
                    bump(id)
                    return empty
                }
            } catch (t: Throwable) {
                Log.w(TAG, "shouldInterceptRequest filter failed, request allowed", t)
            }
            return inner.shouldInterceptRequest(view, request)
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
            pageHost = try { Uri.parse(url ?: "").host ?: "" } catch (_: Throwable) { "" }
            inner.onPageStarted(view, url, favicon)
        }

        override fun doUpdateVisitedHistory(view: WebView, url: String?, isReload: Boolean) {
            try { Uri.parse(url ?: "").host?.let { if (it.isNotEmpty()) pageHost = it } } catch (_: Throwable) {}
            inner.doUpdateVisitedHistory(view, url, isReload)
        }

        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
            inner.shouldOverrideUrlLoading(view, request)

        @Deprecated("Deprecated in Java")
        @Suppress("DEPRECATION")
        override fun shouldOverrideUrlLoading(view: WebView, url: String?): Boolean = inner.shouldOverrideUrlLoading(view, url)

        override fun onPageFinished(view: WebView, url: String?) = inner.onPageFinished(view, url)
        override fun onPageCommitVisible(view: WebView, url: String?) = inner.onPageCommitVisible(view, url)
        override fun onLoadResource(view: WebView, url: String?) = inner.onLoadResource(view, url)
        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) =
            inner.onReceivedError(view, request, error)

        @Deprecated("Deprecated in Java")
        @Suppress("DEPRECATION")
        override fun onReceivedError(view: WebView, errorCode: Int, description: String?, failingUrl: String?) =
            inner.onReceivedError(view, errorCode, description, failingUrl)

        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) =
            inner.onReceivedHttpError(view, request, errorResponse)
        override fun onReceivedHttpAuthRequest(view: WebView, handler: HttpAuthHandler, host: String?, realm: String?) =
            inner.onReceivedHttpAuthRequest(view, handler, host, realm)
        override fun onFormResubmission(view: WebView, dontResend: Message?, resend: Message?) =
            inner.onFormResubmission(view, dontResend, resend)
        override fun onReceivedClientCertRequest(view: WebView, request: ClientCertRequest?) =
            inner.onReceivedClientCertRequest(view, request)
        override fun onReceivedLoginRequest(view: WebView, realm: String?, account: String?, args: String?) =
            inner.onReceivedLoginRequest(view, realm, account, args)
        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError?) =
            inner.onReceivedSslError(view, handler, error)
        override fun onScaleChanged(view: WebView, oldScale: Float, newScale: Float) = inner.onScaleChanged(view, oldScale, newScale)
        override fun onUnhandledKeyEvent(view: WebView, event: KeyEvent?) = inner.onUnhandledKeyEvent(view, event)
        override fun shouldOverrideKeyEvent(view: WebView, event: KeyEvent?): Boolean = inner.shouldOverrideKeyEvent(view, event)
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail?): Boolean =
            inner.onRenderProcessGone(view, detail)
    }

    /**
     * Forwards everything to the plugin's chrome client; refuses pop-ups
     * without a user gesture. Extends the plugin's SecureWebChromeClient
     * because its WebView rejects (AssertionError) any other chrome client.
     */
    class BlockingChrome(
        private val inner: WebChromeClientProxyApi.SecureWebChromeClient,
        @Volatile var client: BlockingClient,
    ) : WebChromeClientProxyApi.SecureWebChromeClient() {
        // The plugin's WebView hands its current WebViewClient to the chrome
        // client (for window.open); the wrapped client needs it too.
        override fun setWebViewClient(webViewClient: WebViewClient) {
            super.setWebViewClient(webViewClient)
            inner.setWebViewClient(webViewClient)
        }

        override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
            try {
                if (client.enabled && !isUserGesture) {
                    bump(client.id)
                    return false
                }
            } catch (t: Throwable) {
                Log.w(TAG, "onCreateWindow filter failed, window allowed", t)
            }
            return inner.onCreateWindow(view, isDialog, isUserGesture, resultMsg)
        }

        override fun onProgressChanged(view: WebView, newProgress: Int) = inner.onProgressChanged(view, newProgress)
        override fun onReceivedTitle(view: WebView, title: String?) = inner.onReceivedTitle(view, title)
        override fun onReceivedIcon(view: WebView, icon: Bitmap?) = inner.onReceivedIcon(view, icon)
        override fun onReceivedTouchIconUrl(view: WebView, url: String?, precomposed: Boolean) =
            inner.onReceivedTouchIconUrl(view, url, precomposed)
        override fun onShowCustomView(view: View?, callback: CustomViewCallback?) = inner.onShowCustomView(view, callback)

        @Deprecated("Deprecated in Java")
        @Suppress("DEPRECATION")
        override fun onShowCustomView(view: View?, requestedOrientation: Int, callback: CustomViewCallback?) =
            inner.onShowCustomView(view, requestedOrientation, callback)

        override fun onHideCustomView() = inner.onHideCustomView()
        override fun onRequestFocus(view: WebView) = inner.onRequestFocus(view)
        override fun onCloseWindow(window: WebView) = inner.onCloseWindow(window)
        override fun onJsAlert(view: WebView, url: String?, message: String?, result: JsResult?): Boolean =
            inner.onJsAlert(view, url, message, result)
        override fun onJsConfirm(view: WebView, url: String?, message: String?, result: JsResult?): Boolean =
            inner.onJsConfirm(view, url, message, result)
        override fun onJsPrompt(view: WebView, url: String?, message: String?, defaultValue: String?, result: JsPromptResult?): Boolean =
            inner.onJsPrompt(view, url, message, defaultValue, result)
        override fun onJsBeforeUnload(view: WebView, url: String?, message: String?, result: JsResult?): Boolean =
            inner.onJsBeforeUnload(view, url, message, result)
        override fun onGeolocationPermissionsShowPrompt(origin: String?, callback: GeolocationPermissions.Callback?) =
            inner.onGeolocationPermissionsShowPrompt(origin, callback)
        override fun onGeolocationPermissionsHidePrompt() = inner.onGeolocationPermissionsHidePrompt()
        override fun onPermissionRequest(request: PermissionRequest?) = inner.onPermissionRequest(request)
        override fun onPermissionRequestCanceled(request: PermissionRequest?) = inner.onPermissionRequestCanceled(request)
        override fun onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean = inner.onConsoleMessage(consoleMessage)
        override fun getDefaultVideoPoster(): Bitmap? = inner.defaultVideoPoster
        override fun getVideoLoadingProgressView(): View? = inner.videoLoadingProgressView
        override fun getVisitedHistory(callback: ValueCallback<Array<String>>?) = inner.getVisitedHistory(callback)
        override fun onShowFileChooser(view: WebView, filePathCallback: ValueCallback<Array<Uri>>?, params: FileChooserParams?): Boolean =
            inner.onShowFileChooser(view, filePathCallback, params)
    }
}
