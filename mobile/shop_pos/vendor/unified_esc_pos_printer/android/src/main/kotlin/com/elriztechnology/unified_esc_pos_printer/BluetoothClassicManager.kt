package com.elriztechnology.unified_esc_pos_printer

import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class BluetoothClassicManager(private val context: Context) {

    companion object {
        // Standard SPP (Serial Port Profile) UUID
        private val SPP_UUID = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")
        private const val MAX_CONNECT_TIMEOUT_MS = 60_000L
        private const val MAX_WRITE_TIMEOUT_MS = 60_000L
        private const val ATTEMPT_ACTIVE = 0
        private const val ATTEMPT_CONNECTED = 1
        private const val ATTEMPT_EXPIRED = 2
        private const val ATTEMPT_FAILED = 3

        // The physical printer link is shared process-wide. Background isolates
        // (e.g. notification handlers) attach their own plugin instance, so the
        // connection must not be owned by a single engine (issue #21).
        //
        // All connection state below is confined to the single-threaded [ops]
        // executor: connects, writes, and disconnects run on it in FIFO order,
        // which makes each write call an atomic print job.
        private val ops = Executors.newSingleThreadExecutor { r ->
            Thread(r, "unified-esc-pos-bt-classic").apply { isDaemon = true }
        }
        // BluetoothSocket.close() aborts an in-flight connect from another
        // thread. Keep the connect on [ops] so later jobs cannot overtake it.
        private val connectWatchdog = Executors.newSingleThreadScheduledExecutor { r ->
            Thread(r, "unified-esc-pos-bt-watchdog").apply { isDaemon = true }
        }
        private val sharedMainHandler = Handler(Looper.getMainLooper())

        private class BluetoothConnectTimeoutException : IOException()

        private fun connectWithinDeadline(
            createSocket: () -> BluetoothSocket,
            deadlineNanos: Long,
        ): BluetoothSocket {
            if (deadlineNanos - System.nanoTime() <= 0L) {
                throw BluetoothConnectTimeoutException()
            }
            val attempt = createSocket()
            val state = AtomicInteger(ATTEMPT_ACTIVE)
            val remainingNanos = deadlineNanos - System.nanoTime()
            if (remainingNanos <= 0L) {
                try { attempt.close() } catch (_: IOException) {}
                throw BluetoothConnectTimeoutException()
            }
            val watchdog = try {
                connectWatchdog.schedule({
                    if (state.compareAndSet(ATTEMPT_ACTIVE, ATTEMPT_EXPIRED)) {
                        try { attempt.close() } catch (_: IOException) {}
                    }
                }, remainingNanos, TimeUnit.NANOSECONDS)
            } catch (error: Exception) {
                try { attempt.close() } catch (_: IOException) {}
                throw error
            }
            try {
                attempt.connect()
                if (deadlineNanos - System.nanoTime() <= 0L) {
                    state.compareAndSet(ATTEMPT_ACTIVE, ATTEMPT_EXPIRED)
                    throw BluetoothConnectTimeoutException()
                }
                if (!state.compareAndSet(ATTEMPT_ACTIVE, ATTEMPT_CONNECTED)) {
                    throw BluetoothConnectTimeoutException()
                }
                return attempt
            } catch (error: Exception) {
                val expired = state.get() == ATTEMPT_EXPIRED
                state.compareAndSet(ATTEMPT_ACTIVE, ATTEMPT_FAILED)
                try { attempt.close() } catch (_: IOException) {}
                if (expired || state.get() == ATTEMPT_EXPIRED) {
                    throw BluetoothConnectTimeoutException()
                }
                throw error
            } finally {
                watchdog.cancel(false)
            }
        }

        private fun connectWithFallbacks(device: BluetoothDevice, timeoutMs: Long): BluetoothSocket {
            val boundedTimeoutMs = timeoutMs.coerceIn(1L, MAX_CONNECT_TIMEOUT_MS)
            val deadlineNanos = System.nanoTime() +
                TimeUnit.MILLISECONDS.toNanos(boundedTimeoutMs)
            try {
                return connectWithinDeadline(
                    { device.createRfcommSocketToServiceRecord(SPP_UUID) },
                    deadlineNanos,
                )
            } catch (error: BluetoothConnectTimeoutException) {
                throw error
            } catch (_: IOException) {
                // A paired printer may reject secure SDP. Try insecure SPP.
            }
            try {
                return connectWithinDeadline(
                    { device.createInsecureRfcommSocketToServiceRecord(SPP_UUID) },
                    deadlineNanos,
                )
            } catch (error: BluetoothConnectTimeoutException) {
                throw error
            } catch (_: IOException) {
                // Some paired printers need the legacy RFCOMM channel fallback.
            }
            return connectWithinDeadline({
                val method = device.javaClass.getMethod(
                    "createRfcommSocket",
                    Int::class.javaPrimitiveType,
                )
                method.invoke(device, 1) as BluetoothSocket
            }, deadlineNanos)
        }

        private var socket: BluetoothSocket? = null
        private var outputStream: OutputStream? = null
        private var inputThread: Thread? = null
        private var connectedAddress: String? = null
        // A native write may ignore interruption on a faulty SPP link. After
        // its deadline, do not reuse the printer until both the writer and
        // socket closer have actually exited.
        private var stalledWriteThread: Thread? = null
        private var stalledCloseThread: Thread? = null

        // Instances (one per Flutter engine) currently holding the connection.
        // The socket closes only when the last lease is released.
        private val leaseHolders = mutableSetOf<BluetoothClassicManager>()

        private val instances = CopyOnWriteArrayList<BluetoothClassicManager>()

        // Runs on the ops thread.
        private fun closeConnection() {
            inputThread?.interrupt()
            inputThread = null
            try { outputStream?.close() } catch (_: IOException) {}
            outputStream = null
            try { socket?.close() } catch (_: IOException) {}
            socket = null
            connectedAddress = null
        }

        // Runs on [ops]. A timed-out write must release the operation queue
        // without allowing a second receipt onto the uncertain old link.
        private fun abandonStalledConnection(writer: Thread) {
            stalledWriteThread = writer
            val oldSocket = socket
            inputThread?.interrupt()
            inputThread = null
            outputStream = null
            socket = null
            connectedAddress = null
            leaseHolders.clear()
            stalledCloseThread = Thread {
                try { oldSocket?.close() } catch (_: IOException) {}
            }.apply {
                name = "unified-esc-pos-bt-close"
                isDaemon = true
                start()
            }
            broadcastState("disconnected")
        }

        // Runs on [ops]. The native queue may proceed after a timeout, but a
        // different connection or write cannot start while old I/O survives.
        private fun stalledOperationActive(): Boolean {
            if (stalledWriteThread?.isAlive == true || stalledCloseThread?.isAlive == true) {
                return true
            }
            stalledWriteThread = null
            stalledCloseThread = null
            return false
        }

        private fun broadcastState(state: String) {
            sharedMainHandler.post {
                for (instance in instances) {
                    instance.connectionStateCallback?.invoke(state)
                }
            }
        }
    }

    private val bluetoothAdapter: BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    private val mainHandler = Handler(Looper.getMainLooper())

    private var activity: Activity? = null

    // Scan state (per engine instance)
    private var scanEventSink: EventChannel.EventSink? = null
    private val discoveredDevices = mutableListOf<Map<String, String>>()
    private var discoveryReceiver: BroadcastReceiver? = null
    private var discoveryTimeoutRunnable: Runnable? = null

    var connectionStateCallback: ((String) -> Unit)? = null

    init {
        instances.add(this)
    }

    val scanStreamHandler = object : EventChannel.StreamHandler {
        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            scanEventSink = events
        }

        override fun onCancel(arguments: Any?) {
            scanEventSink = null
        }
    }

    fun setActivity(activity: Activity?) {
        this.activity = activity
    }

    fun getBondedDevices(result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        if (adapter == null) {
            result.success(emptyList<Map<String, String>>())
            return
        }

        try {
            val bonded = adapter.bondedDevices?.map { device ->
                mapOf(
                    "name" to (device.name ?: device.address),
                    "address" to device.address
                )
            } ?: emptyList()
            result.success(bonded)
        } catch (e: SecurityException) {
            result.error("PERMISSION_DENIED", "Cannot access bonded devices", null)
        }
    }

    fun startDiscovery(timeoutMs: Long, result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        if (adapter == null) {
            result.error("UNAVAILABLE", "Bluetooth adapter not available", null)
            return
        }

        discoveredDevices.clear()
        stopDiscoveryInternal()

        discoveryReceiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context, intent: Intent) {
                when (intent.action) {
                    BluetoothDevice.ACTION_FOUND -> {
                        val device: BluetoothDevice? =
                            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                        device?.let {
                            val address = it.address
                            if (discoveredDevices.none { d -> d["address"] == address }) {
                                val name = try { it.name } catch (_: SecurityException) { null }

                                discoveredDevices.add(
                                    mapOf(
                                        "name" to (name ?: address),
                                        "address" to address
                                    )
                                )

                                mainHandler.post {
                                    scanEventSink?.success(discoveredDevices.toList())
                                }
                            }
                        }
                    }
                    BluetoothAdapter.ACTION_DISCOVERY_FINISHED -> {
                        stopDiscoveryInternal()
                    }
                }
            }
        }

        val filter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_FOUND)
            addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED)
        }

        context.registerReceiver(discoveryReceiver, filter)

        try {
            adapter.startDiscovery()
        } catch (e: SecurityException) {
            stopDiscoveryInternal()
            result.error("PERMISSION_DENIED", "Bluetooth discovery permission denied", null)
            return
        }

        // Auto-stop after timeout
        discoveryTimeoutRunnable = Runnable { stopDiscoveryInternal() }
        mainHandler.postDelayed(discoveryTimeoutRunnable!!, timeoutMs)

        result.success(null)
    }

    fun stopDiscovery(result: MethodChannel.Result) {
        stopDiscoveryInternal()
        result.success(null)
    }

    private fun stopDiscoveryInternal() {
        discoveryTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        discoveryTimeoutRunnable = null

        discoveryReceiver?.let {
            try {
                context.unregisterReceiver(it)
            } catch (_: IllegalArgumentException) {
                // Not registered
            }
        }

        discoveryReceiver = null

        try {
            bluetoothAdapter?.cancelDiscovery()
        } catch (_: SecurityException) {}
    }

    fun connect(address: String, timeoutMs: Long, result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        if (adapter == null) {
            result.error("UNAVAILABLE", "Bluetooth adapter not available", null)
            return
        }

        val device: BluetoothDevice
        try {
            device = adapter.getRemoteDevice(address)
        } catch (e: Exception) {
            result.error("INVALID_ADDRESS", "Invalid Bluetooth printer address", null)
            return
        }

        ops.execute {
            if (stalledOperationActive()) {
                mainHandler.post {
                    result.error("PRINTER_BUSY", "Previous Bluetooth write has not stopped", null)
                }
                return@execute
            }
            // Pairing is an operating-system decision and may change after the
            // app enumerated bonded devices or saved an address. Re-check at
            // the serialized RFCOMM boundary before both live-socket reuse and
            // a new connection so test tickets and sale receipts fail closed.
            try {
                if (device.bondState != BluetoothDevice.BOND_BONDED) {
                    mainHandler.post {
                        result.error(
                            "NOT_BONDED",
                            "Bluetooth printer is not currently paired",
                            null
                        )
                    }
                    return@execute
                }
            } catch (e: SecurityException) {
                mainHandler.post {
                    result.error(
                        "PERMISSION_DENIED",
                        "Cannot verify Bluetooth pairing",
                        null
                    )
                }
                return@execute
            }

            // Reuse the live connection when another isolate (or this one)
            // already connected to the same printer.
            if (connectedAddress == address && socket?.isConnected == true) {
                leaseHolders.add(this)
                mainHandler.post {
                    connectionStateCallback?.invoke("connected")
                    result.success(null)
                }
                return@execute
            }

            // Connected to a different printer: only tear it down when no
            // other isolate still holds it.
            val othersHold = leaseHolders.any { it !== this }
            if (socket != null && othersHold) {
                mainHandler.post {
                    result.error(
                        "PRINTER_BUSY",
                        "Another print job is using the Bluetooth connection",
                        null
                    )
                }
                return@execute
            }

            closeConnection()
            leaseHolders.clear()

            try {
                // Cancel discovery before connecting (improves reliability)
                try { adapter.cancelDiscovery() } catch (_: SecurityException) {}

                // Try secure RFCOMM first, then insecure, then reflection fallback.
                // Pre-paired devices from OS settings often fail the secure SDP
                // lookup, so fallbacks are essential.
                val sock = connectWithFallbacks(device, timeoutMs)

                socket = sock
                outputStream = sock.outputStream
                connectedAddress = address
                leaseHolders.add(this)

                startInputMonitor(sock)

                mainHandler.post {
                    connectionStateCallback?.invoke("connected")
                    result.success(null)
                }
            } catch (_: BluetoothConnectTimeoutException) {
                mainHandler.post {
                    result.error("CONNECTION_TIMEOUT", "Bluetooth Classic connection timed out", null)
                }
            } catch (e: SecurityException) {
                mainHandler.post {
                    result.error("PERMISSION_DENIED", "Bluetooth connect permission denied", null)
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("CONNECTION_FAILED", "Bluetooth Classic connection failed", null)
                }
            }
        }
    }

    // Monitor for remote disconnection. Runs until the socket closes.
    private fun startInputMonitor(sock: BluetoothSocket) {
        val thread = Thread {
            try {
                val inputStream = sock.inputStream
                val buffer = ByteArray(1024)
                while (!Thread.currentThread().isInterrupted) {
                    val bytesRead = inputStream.read(buffer)
                    if (bytesRead == -1) {
                        break
                    }
                }
            } catch (_: IOException) {
                // Connection lost
            }
            ops.execute {
                if (socket === sock) {
                    closeConnection()
                    leaseHolders.clear()
                    broadcastState("disconnected")
                }
            }
        }
        thread.isDaemon = true
        thread.start()
        inputThread = thread
    }

    fun write(data: ByteArray, chunkSize: Int, chunkDelayMs: Int, result: MethodChannel.Result) {
        ops.execute {
            if (stalledOperationActive()) {
                mainHandler.post {
                    result.error("PRINTER_BUSY", "Previous Bluetooth write has not stopped", null)
                }
                return@execute
            }
            val os = outputStream
            if (os == null) {
                mainHandler.post {
                    result.error("NOT_CONNECTED", "Bluetooth Classic not connected", null)
                }
                return@execute
            }

            val finished = CountDownLatch(1)
            val failure = AtomicReference<Throwable?>(null)
            val writer = Thread {
                try {
                    // Keep the whole print job serialized and pace chunks for
                    // inexpensive SPP modules with small internal buffers.
                    val step = if (chunkSize > 0) chunkSize else data.size.coerceAtLeast(1)
                    var offset = 0
                    while (offset < data.size) {
                        val len = minOf(step, data.size - offset)
                        os.write(data, offset, len)
                        os.flush()
                        offset += len
                        if (chunkDelayMs > 0 && offset < data.size) {
                            Thread.sleep(chunkDelayMs.toLong())
                        }
                    }
                } catch (error: Throwable) {
                    failure.set(error)
                } finally {
                    finished.countDown()
                }
            }.apply {
                name = "unified-esc-pos-bt-write"
                isDaemon = true
                start()
            }
            val completed = try {
                finished.await(MAX_WRITE_TIMEOUT_MS, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                false
            }
            if (!completed) {
                writer.interrupt()
                abandonStalledConnection(writer)
                mainHandler.post {
                    result.error("WRITE_TIMEOUT", "Bluetooth Classic write timed out", null)
                }
                return@execute
            }
            if (failure.get() != null) {
                closeConnection()
                leaseHolders.clear()
                broadcastState("disconnected")
                mainHandler.post {
                    result.error("WRITE_FAILED", "Bluetooth Classic write failed", null)
                }
                return@execute
            }
            mainHandler.post { result.success(null) }
        }
    }

    fun disconnect(result: MethodChannel.Result) {
        ops.execute {
            releaseLease()
            mainHandler.post {
                connectionStateCallback?.invoke("disconnected")
                result.success(null)
            }
        }
    }

    fun dispose() {
        stopDiscoveryInternal()
        instances.remove(this)
        ops.execute { releaseLease() }
    }

    // Runs on the ops thread. Closes the socket only when the last isolate
    // holding the connection releases it.
    private fun releaseLease() {
        leaseHolders.remove(this)
        if (leaseHolders.isEmpty()) {
            closeConnection()
        }
    }
}
