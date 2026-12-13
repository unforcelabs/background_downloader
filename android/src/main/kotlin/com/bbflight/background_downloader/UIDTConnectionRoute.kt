package com.bbflight.background_downloader

import java.net.Proxy
import java.net.URL
import java.net.URLConnection

/** JobService updates its own assignment on main while TaskRunner opens on IO. */
internal class UIDTConnectionRoute(
    @Volatile var assigned: ((URL, Proxy) -> URLConnection)?
) {
    fun open(url: URL, proxy: Proxy): URLConnection {
        val network = assigned
        // A direct loopback request never traverses a physical network.
        val local = proxy == Proxy.NO_PROXY && (
            url.host.equals("localhost", ignoreCase = true) ||
                url.host == "127.0.0.1" || url.host == "[::1]"
            )
        return if (network == null || local) url.openConnection(proxy) else network(url, proxy)
    }
}
