package com.caspe.caspe_inventory

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Sends ESC/POS bytes to a paired Bluetooth Classic thermal printer over the
 * standard serial port profile (SPP). Uses only Android's own Bluetooth API,
 * which has stayed the same since Android 2.0, so no third-party plugin is needed.
 *
 * Every print opens a connection, writes the receipt in small pieces, waits for
 * the printer to take it, and closes. Prints run one at a time on a background
 * thread, so two quick taps never fight over the printer.
 */
class BluetoothPrinter(private val context: Context) {
    companion object {
        // The standard serial port profile ID used by almost all thermal printers.
        private val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
        private const val CHUNK = 512
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private val adapter: BluetoothAdapter?
        get() = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    /** Android 12 and later need the "Nearby devices" permission to talk to paired devices. */
    private fun hasPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    fun state(result: MethodChannel.Result) {
        val a = adapter
        result.success(
            mapOf(
                "supported" to (a != null),
                "enabled" to (a?.isEnabled == true),
                "permission" to hasPermission(),
            )
        )
    }

    @SuppressLint("MissingPermission")
    fun paired(result: MethodChannel.Result) {
        val a = adapter ?: return result.error("NO_BLUETOOTH", "This device has no Bluetooth.", null)
        if (!hasPermission()) return result.error("NO_PERMISSION", "Bluetooth permission is off.", null)
        if (!a.isEnabled) return result.error("OFF", "Bluetooth is off.", null)
        try {
            val list = a.bondedDevices.map { d ->
                mapOf("name" to (d.name ?: d.address), "address" to d.address)
            }.sortedBy { (it["name"] ?: "").lowercase() }
            result.success(list)
        } catch (e: SecurityException) {
            result.error("NO_PERMISSION", "Bluetooth permission is off.", null)
        }
    }

    @SuppressLint("MissingPermission")
    fun print(address: String, bytes: ByteArray, result: MethodChannel.Result) {
        val a = adapter ?: return result.error("NO_BLUETOOTH", "This device has no Bluetooth.", null)
        if (!hasPermission()) return result.error("NO_PERMISSION", "Bluetooth permission is off.", null)
        if (!a.isEnabled) return result.error("OFF", "Bluetooth is off.", null)
        worker.execute {
            var socket: BluetoothSocket? = null
            try {
                val device = try {
                    a.getRemoteDevice(address)
                } catch (e: IllegalArgumentException) {
                    return@execute reply { result.error("NOT_PAIRED", "The saved printer address is not valid.", null) }
                }
                if (device.bondState != BluetoothDevice.BOND_BONDED) {
                    return@execute reply { result.error("NOT_PAIRED", "The printer is no longer paired with this tablet.", null) }
                }
                // A running device search slows down connecting a lot.
                try {
                    if (a.isDiscovering) a.cancelDiscovery()
                } catch (_: SecurityException) {
                }
                val connected = try {
                    open(device)
                } catch (e: Exception) {
                    return@execute reply { result.error("CONNECT_FAILED", "Could not connect to the printer.", e.message) }
                }
                socket = connected
                try {
                    val out = connected.outputStream
                    var i = 0
                    while (i < bytes.size) {
                        val n = minOf(CHUNK, bytes.size - i)
                        out.write(bytes, i, n)
                        out.flush()
                        i += n
                        Thread.sleep(15) // small printers have small buffers
                    }
                    // Give the printer time to take everything before the link closes.
                    Thread.sleep(400L + bytes.size / 8)
                } catch (e: Exception) {
                    return@execute reply { result.error("WRITE_FAILED", "The printer stopped while printing.", e.message) }
                }
                reply { result.success(null) }
            } finally {
                try {
                    socket?.close()
                } catch (_: IOException) {
                }
            }
        }
    }

    /** Tries the three ways cheap printers accept a connection, most standard first. */
    @SuppressLint("MissingPermission")
    private fun open(device: BluetoothDevice): BluetoothSocket {
        val ways = listOf<() -> BluetoothSocket>(
            { device.createRfcommSocketToServiceRecord(SPP) },
            { device.createInsecureRfcommSocketToServiceRecord(SPP) },
            {
                device.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
                    .invoke(device, 1) as BluetoothSocket
            },
        )
        var last: Exception? = null
        for (make in ways) {
            var s: BluetoothSocket? = null
            try {
                s = make()
                s.connect()
                return s
            } catch (e: Exception) {
                last = e
                try {
                    s?.close()
                } catch (_: IOException) {
                }
            }
        }
        throw IOException("All connection methods failed", last)
    }

    private fun reply(block: () -> Unit) {
        main.post(block)
    }
}
