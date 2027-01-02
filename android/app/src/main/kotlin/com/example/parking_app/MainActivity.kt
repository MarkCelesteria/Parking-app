package com.example.parking_app

import android.app.KeyguardManager
import android.bluetooth.BluetoothManager
import android.content.Intent
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.provider.DocumentsContract
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var voice: TextToSpeech? = null
    private val prefs get() = getSharedPreferences("parkit_device", MODE_PRIVATE)

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val updates = UpdateInstaller(this)
        MethodChannel(engine.dartExecutor.binaryMessenger,"com.parkit/device").setMethodCallHandler { call, result ->
            try {
                when(call.method) {
                    "updateDirectory" -> result.success(updates.directory())
                    "cacheBytes" -> Thread {
                        val size = runCatching { cacheDir.walkTopDown().filter { it.isFile }.sumOf { it.length() } }.getOrDefault(0L)
                        runOnUiThread { result.success(size) }
                    }.start()
                    "thermal" -> result.success(if (Build.VERSION.SDK_INT >= 29)
                        getSystemService(android.os.PowerManager::class.java).currentThermalStatus else 0)
                    "cleanInstalledUpdate" -> background(result) { updates.cleanInstalledUpdate() }
                    "canInstallUpdate" -> result.success(updates.canInstall())
                    "allowUpdate" -> { updates.requestPermission(); result.success(null) }
                    "installUpdate" -> updates.install(call.arguments as String, result)
                    "authenticate" -> {
                        if (pending != null) result.success(false)
                        else if (Build.VERSION.SDK_INT >= 29) {
                            val prompt = BiometricPrompt.Builder(this).setTitle("ParkIT owner access")
                                .setDeviceCredentialAllowed(true).build()
                            prompt.authenticate(CancellationSignal(), mainExecutor, object: BiometricPrompt.AuthenticationCallback(){
                                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) { result.success(true) }
                                override fun onAuthenticationError(code:Int, text:CharSequence) { result.success(false) }
                            })
                        } else {
                            val intent = getSystemService(KeyguardManager::class.java)
                                .createConfirmDeviceCredentialIntent("ParkIT owner access", null)
                            if (intent==null) result.success(false)
                            else { startActivityForResult(intent,7601); pending=result }
                        }
                    }
                    "speak" -> {
                        val text=call.arguments as String
                        if (voice==null) voice=TextToSpeech(this){ status ->
                            if(status==TextToSpeech.SUCCESS) voice?.speak(text,TextToSpeech.QUEUE_FLUSH,null,"plate")
                        } else voice?.speak(text,TextToSpeech.QUEUE_FLUSH,null,"plate")
                        result.success(null)
                    }
                    "folder" -> {
                        if(pending!=null) result.success(false)
                        else {
                            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION),7602)
                            pending=result
                        }
                    }
                    "backup" -> {
                        val bytes=call.argument<ByteArray>("bytes")!!
                        val name=call.argument<String>("name")!!
                        background(result){
                            val uri=Uri.parse(prefs.getString("folder",null)!!)
                            val dir=DocumentsContract.buildDocumentUriUsingTree(uri,DocumentsContract.getTreeDocumentId(uri))
                            val file=DocumentsContract.createDocument(contentResolver,dir,"application/json",name)!!
                            contentResolver.openOutputStream(file)!!.use { it.write(bytes) }
                        }
                    }
                    "printers" -> result.success(getSystemService(BluetoothManager::class.java).adapter?.bondedDevices
                        ?.associate { it.address to (it.name ?: it.address) } ?: emptyMap<String,String>())
                    "print" -> {
                        val address=call.argument<String>("address")!!
                        val text=call.argument<String>("text")!!
                        background(result){
                            val printer=getSystemService(BluetoothManager::class.java).adapter!!.getRemoteDevice(address)
                            printer.createRfcommSocketToServiceRecord(UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")).use { socket ->
                                socket.connect()
                                socket.outputStream.apply { write(text.toByteArray(Charsets.US_ASCII));flush() }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch(e:Exception){result.error("device",e.message,null)}
        }
    }

    private fun background(result:MethodChannel.Result, job:()->Unit){
        Thread {
            try { job(); runOnUiThread {result.success(true)} }
            catch(e:Exception){runOnUiThread{result.error("device",e.message,null)}}
        }.start()
    }

    override fun onActivityResult(code:Int,status:Int,data:Intent?){
        if(code!=7601 && code!=7602){super.onActivityResult(code,status,data);return}
        val answer=pending
        pending=null
        try{
            if(status==RESULT_OK && code==7602){
                val uri=data?.data!!
                contentResolver.takePersistableUriPermission(uri,Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                prefs.edit().putString("folder",uri.toString()).apply()
            }
            answer?.success(status==RESULT_OK)
        } catch(e:Exception){answer?.success(false)}
    }

    override fun onDestroy(){ voice?.shutdown();super.onDestroy() }
}
