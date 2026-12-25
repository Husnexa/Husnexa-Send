package pk.husnexa.send

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.widget.Toast
import java.io.File
import java.io.InputStream
import java.util.zip.ZipFile

/** Hands a received app to Android, which asks the user. `.apks` holds the parts of one app. */
fun install(context: Context, file: File): Boolean {
    val installer = context.packageManager.packageInstaller
    val id = installer.createSession(
        PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL),
    )
    try {
        installer.openSession(id).use { session ->
            fun add(name: String, size: Long, input: InputStream) = input.use { from ->
                session.openWrite(name, 0, size).use { to ->
                    from.copyTo(to, 1 shl 20)
                    session.fsync(to)
                }
            }
            if (file.extension.lowercase() == "apks") {
                ZipFile(file).use { zip ->
                    // The parts of an app hardly shrink. A small file that unpacks to a huge one is not an app.
                    val size = zip.entries().asSequence().sumOf { maxOf(it.size, 0L) }
                    require(size <= file.length() * 4 && size < file.usableSpace) { "✕ ${file.name}" }
                    zip.entries().asSequence().filter { it.name.endsWith(".apk") }.forEachIndexed { index, entry ->
                        add("part$index.apk", entry.size, zip.getInputStream(entry))
                    }
                }
            } else {
                add("app.apk", file.length(), file.inputStream())
            }
            val answer = Intent(context, InstallReceiver::class.java)
            val changeable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val pending = PendingIntent.getBroadcast(context, id, answer, PendingIntent.FLAG_UPDATE_CURRENT or changeable)
            session.commit(pending.intentSender)
        }
    } catch (e: Exception) {
        // Otherwise the half-written copy would stay on the phone.
        runCatching { installer.abandonSession(id) }
        throw e
    }
    return true
}

class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val question = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
                context.startActivity(question.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            PackageInstaller.STATUS_SUCCESS, PackageInstaller.STATUS_FAILURE_ABORTED -> {}
            else -> {
                val reason = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                Toast.makeText(context, reason ?: "✕", Toast.LENGTH_LONG).show()
            }
        }
    }
}
