package com.bbflight.background_downloader

import java.io.IOException
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL
import java.net.URLConnection
import java.net.URLStreamHandler
import java.util.concurrent.CountDownLatch
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

class UIDTConnectionRouteTest {
    private fun connection(url: URL) = object : URLConnection(url) {
        override fun connect() = error("No sockets in this test")
    }

    private fun url(host: String, direct: (URL, Proxy) -> URLConnection): URL =
        URL(null, "http://$host/upload", object : URLStreamHandler() {
            override fun openConnection(u: URL): URLConnection = error("Proxy argument dropped")
            override fun openConnection(u: URL, p: Proxy): URLConnection = direct(u, p)
        })

    @Test
    fun reassignmentAffectsOnlyNewConnectionsOfThatJob() {
        val target = url("server.invalid") { _, _ -> error("Unexpected default route") }
        val first = connection(target)
        val second = connection(target)
        val started = CountDownLatch(1)
        val finish = CountDownLatch(1)
        val active = UIDTConnectionRoute { _, _ ->
            started.countDown()
            check(finish.await(5, TimeUnit.SECONDS))
            first
        }
        val sibling = UIDTConnectionRoute { _, _ -> first }
        val pending = FutureTask { active.open(target, Proxy.NO_PROXY) }
        Thread(pending).start()
        var calls = 0
        try {
            check(started.await(5, TimeUnit.SECONDS))
            active.assigned = { _, _ -> calls++; second }
            assertEquals(0, calls)
        } finally {
            finish.countDown()
        }
        assertSame(first, pending.get(5, TimeUnit.SECONDS))
        assertSame(first, sibling.open(target, Proxy.NO_PROXY))
        assertSame(second, active.open(target, Proxy.NO_PROXY))
        assertEquals(1, calls)
    }

    @Test
    fun missingOrClearedAssignmentUsesDefaultRouteAndPreservesProxy() {
        val proxy = Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved("proxy.invalid", 80))
        val calls = mutableListOf<String>()
        val target = url("server.invalid") { u, p ->
            // URL.openConnection may wrap an application proxy.
            assertEquals(proxy, p)
            calls.add("default")
            connection(u)
        }
        val route = UIDTConnectionRoute(null)
        assertSame(target, route.open(target, proxy).url)
        route.assigned = { u, p ->
            assertSame(proxy, p)
            calls.add("assigned")
            connection(u)
        }
        assertSame(target, route.open(target, proxy).url)
        route.assigned = null
        assertSame(target, route.open(target, proxy).url)
        assertEquals(listOf("default", "assigned", "default"), calls)
    }

    @Test
    fun failedAssignedNetworkNeverReopensOnDefaultRoute() {
        val target = url("server.invalid") { _, _ -> error("Would replay a request") }
        var calls = 0
        val route = UIDTConnectionRoute { _, _ ->
            calls++
            throw IOException("network lost")
        }
        assertThrows(IOException::class.java) { route.open(target, Proxy.NO_PROXY) }
        assertEquals(1, calls)
    }

    @Test
    fun directLoopbackStaysLocalButAnExplicitProxyStillUsesAssignedNetwork() {
        val proxy = Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved("proxy.invalid", 80))
        val route = UIDTConnectionRoute { u, p -> assertSame(proxy, p); connection(u) }
        for (host in listOf("127.0.0.1", "[::1]", "LOCALHOST")) {
            val local = url(host) { u, p -> assertSame(Proxy.NO_PROXY, p); connection(u) }
            assertSame(local, route.open(local, Proxy.NO_PROXY).url)
            assertSame(local, route.open(local, proxy).url)
        }
    }
}
