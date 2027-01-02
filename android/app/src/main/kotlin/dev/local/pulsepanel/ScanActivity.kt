package dev.local.pulsepanel

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.util.Size
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import dev.local.remotelink.core.PairingCode
import java.util.concurrent.Executors

/** 扫 Mac 设置里的配对二维码,扫到即返回 */
class ScanActivity : ComponentActivity() {
    private val analysis = Executors.newSingleThreadExecutor()
    private lateinit var preview: PreviewView
    private var done = false

    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) startCamera() else close("需要相机权限才能扫码")
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        preview = PreviewView(this)
        setContentView(preview)
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            startCamera()
        } else {
            permission.launch(Manifest.permission.CAMERA)
        }
    }

    override fun onDestroy() {
        analysis.shutdown()
        super.onDestroy()
    }

    private fun startCamera() {
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            val provider = future.get()
            val view = Preview.Builder().build().also { it.surfaceProvider = preview.surfaceProvider }
            val frames = ImageAnalysis.Builder()
                .setResolutionSelector(
                    ResolutionSelector.Builder()
                        .setResolutionStrategy(
                            ResolutionStrategy(Size(1280, 720), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER),
                        )
                        .build(),
                )
                .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                .build()
            frames.setAnalyzer(analysis, ::analyze)
            val camera = if (provider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) {
                CameraSelector.DEFAULT_BACK_CAMERA
            } else {
                CameraSelector.DEFAULT_FRONT_CAMERA
            }
            try {
                provider.bindToLifecycle(this, camera, view, frames)
            } catch (_: IllegalArgumentException) {
                close("这台设备打不开相机")
            }
        }, ContextCompat.getMainExecutor(this))
    }

    /** 二维码自带定位点,不用按画面方向旋转 */
    private fun analyze(image: ImageProxy) {
        image.use {
            val plane = it.planes[0]
            val data = ByteArray(plane.rowStride * it.height)
            plane.buffer.get(data, 0, minOf(plane.buffer.remaining(), data.size))
            val source = PlanarYUVLuminanceSource(data, plane.rowStride, it.height, 0, 0, it.width, it.height, false)
            val text = try {
                QRCodeReader().decode(
                    BinaryBitmap(HybridBinarizer(source)),
                    mapOf(DecodeHintType.CHARACTER_SET to "UTF-8", DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE)),
                ).text
            } catch (_: NotFoundException) {
                return
            } catch (_: ReaderException) {
                return
            }
            runOnUiThread { scanned(text) }
        }
    }

    private fun scanned(text: String) {
        if (done) return
        when (PairingCode.decode(text)) {
            is PairingCode.Outcome.Ok -> {
                done = true
                setResult(RESULT_OK, Intent().putExtra(EXTRA_CODE, text))
                finish()
            }
            PairingCode.Outcome.NewerVersion -> close("配对码来自更新版本的 Pulse,请先升级副屏")
            PairingCode.Outcome.NotPairingCode -> Unit
        }
    }

    private fun close(message: String) {
        done = true
        Toast.makeText(this, message, Toast.LENGTH_LONG).show()
        finish()
    }

    companion object {
        const val EXTRA_CODE = "code"
    }
}
