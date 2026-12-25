package pk.husnexa.send

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.media.MediaScannerConnection
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** What Flutter cannot do by itself on Android. The other end is lib/platform.dart. */
class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // Without it many phones never hear the other devices call.
        if (multicast == null) {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            multicast = wifi.createMulticastLock("husnexa").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        if (state == null) takeShared(intent)
    }

    /**
     * Android may take the screen away and build it again, for example when the letters become bold or the memory gets
     * short. The app itself lives on, with its transfers and questions.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        pages ?: FlutterEngine(context.applicationContext).also { pages = it }

    /** Back on the first page only puts the app away. */
    override fun popSystemNavigator(): Boolean = moveTaskToBack(true)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeShared(intent)
    }

    override fun onResume() {
        super.onResume()
        isOpen = true
        getSystemService(NotificationManager::class.java).cancel(QUESTION)
    }

    override fun onPause() {
        isOpen = false
        super.onPause()
    }

    override fun onDestroy() {
        val closed = isFinishing
        super.onDestroy()
        // The user has closed the app: then it is really gone.
        if (closed) Process.killProcess(Process.myPid())
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "husnexa")
        channel.setMethodCallHandler { call, result ->
            try {
                handle(call, result)
            } catch (e: Exception) {
                result.error("failed", e.message, null)
            }
        }
    }

    /** Runs slow work away from the screen. */
    private fun slowly(result: MethodChannel.Result, job: () -> Any?) = work.execute {
        val answer = runCatching(job)
        main.post {
            answer.fold({ result.success(it) }, { result.error("failed", it.message ?: it.toString(), null) })
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "info" -> result.success(info())
            "ready" -> {
                ready = true
                waiting.forEach { (event, value) -> channel.invokeMethod(event, value) }
                waiting.clear()
                result.success(null)
            }
            "pickFiles" -> pick(result, PICK, document("*/*"))
            "pickPhotos" -> pick(
                result, PICK,
                document("*/*").putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*")),
            )
            "pickFolder" -> pick(result, PICK_FOLDER, Intent(Intent.ACTION_OPEN_DOCUMENT_TREE))
            "paste" -> {
                val clip = (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).primaryClip
                val uris = (0 until (clip?.itemCount ?: 0)).mapNotNull { clip!!.getItemAt(it).uri }
                slowly(result) { uris.map(::describe) }
            }
            "hold" -> {
                val uris = call.arguments<List<String>>()!!
                slowly(result) { holdAll(uris) }
            }
            "release" -> {
                call.arguments<List<Int>>()!!.forEach { ParcelFileDescriptor.adoptFd(it).close() }
                result.success(null)
            }
            "open" -> open(call.arguments()!!, result)
            "reveal" -> result.success(reveal(File(call.arguments<String>()!!)))
            "share" -> {
                val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, call.arguments<String>())
                startActivity(Intent.createChooser(send, null))
                result.success(null)
            }
            "askPermissions" -> askPermissions(result)
            "announce" -> {
                val paths = call.arguments<List<String>>()!!
                MediaScannerConnection.scanFile(applicationContext, paths.toTypedArray(), null, null)
                result.success(null)
            }
            "working" -> {
                WorkService.show(applicationContext, call.argument("title"), call.argument("percent") ?: 0)
                result.success(null)
            }
            "stay" -> {
                WorkService.stay(applicationContext, call.argument<String>("text").takeIf { call.argument<Boolean>("on") == true })
                result.success(null)
            }
            "attention" -> {
                if (!isOpen) question(this, call.argument("title")!!, call.argument("text")!!)
                result.success(null)
            }
            "apps" -> slowly(result, ::apps)
            "appIcon" -> {
                val id = call.arguments<String>()!!
                slowly(result) { icon(id) }
            }
            "packApp" -> {
                val id = call.arguments<String>()!!
                slowly(result) { pack(id) }
            }
            else -> result.notImplemented()
        }
    }

    private fun info(): Map<String, String> {
        fun public(kind: String) = Environment.getExternalStoragePublicDirectory(kind).path
        val maker = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
        return mapOf(
            "home" to filesDir.path,
            "downloads" to public(Environment.DIRECTORY_DOWNLOADS),
            "documents" to public(Environment.DIRECTORY_DOCUMENTS),
            "pictures" to public(Environment.DIRECTORY_PICTURES),
            "videos" to public(Environment.DIRECTORY_MOVIES),
            "music" to public(Environment.DIRECTORY_MUSIC),
            "model" to if (Build.MODEL.startsWith(maker, true)) Build.MODEL else "$maker ${Build.MODEL}",
        )
    }

    // Picking

    private fun document(type: String) = Intent(Intent.ACTION_OPEN_DOCUMENT)
        .addCategory(Intent.CATEGORY_OPENABLE)
        .setType(type)
        .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)

    private fun pick(result: MethodChannel.Result, code: Int, intent: Intent) {
        picking?.success(emptyList<Any>())
        picking = result
        startActivityForResult(intent, code)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(code: Int, answer: Int, data: Intent?) {
        super.onActivityResult(code, answer, data)
        if (code != PICK && code != PICK_FOLDER) return
        val result = picking ?: return
        picking = null
        if (answer != Activity.RESULT_OK || data == null) return result.success(emptyList<Any>())
        if (code == PICK_FOLDER) {
            val tree = data.data!!
            return slowly(result) { walk(tree) }
        }
        val clip = data.clipData
        val uris = if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOfNotNull(data.data)
        slowly(result) {
            uris.map { uri ->
                // So that "My files" can still open it tomorrow.
                runCatching {
                    contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                describe(uri)
            }
        }
    }

    private fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        if (uri.scheme == "content") {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                if (it.moveToFirst()) {
                    name = it.getString(0)
                    if (!it.isNull(1)) size = it.getLong(1)
                }
            }
        }
        var title = name ?: uri.lastPathSegment?.substringAfterLast('/') ?: "file"
        if (!title.contains('.')) {
            val ending = MimeTypeMap.getSingleton().getExtensionFromMimeType(contentResolver.getType(uri))
            if (ending != null) title += ".$ending"
        }
        return mapOf("uri" to uri.toString(), "name" to title, "size" to size)
    }

    /** Every file of a folder, with its place in the folder as the name. */
    private fun walk(tree: Uri): List<Map<String, Any?>> {
        val found = ArrayList<Map<String, Any?>>()
        val root = DocumentsContract.getTreeDocumentId(tree)
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE,
        )
        val rootName = contentResolver.query(
            DocumentsContract.buildDocumentUriUsingTree(tree, root), columns, null, null, null,
        )?.use { if (it.moveToFirst()) it.getString(1) else null } ?: "Folder"

        fun list(id: String, path: String) {
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            val folders = ArrayList<Pair<String, String>>()
            contentResolver.query(children, columns, null, null, null)?.use {
                while (it.moveToNext()) {
                    val name = "$path/${it.getString(1).replace('/', '_')}"
                    if (it.getString(2) == Document.MIME_TYPE_DIR) {
                        folders.add(it.getString(0) to name)
                    } else {
                        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, it.getString(0))
                        found.add(mapOf("uri" to uri.toString(), "name" to name, "size" to it.getLong(3)))
                    }
                }
            }
            folders.forEach { (child, name) -> list(child, name) }
        }
        list(root, rootName)
        return found
    }

    /** All or nothing. The error carries the place of the file that cannot be read. */
    private fun holdAll(uris: List<String>): List<Int> {
        val held = ArrayList<Int>()
        uris.forEachIndexed { index, uri ->
            try {
                held.add(hold(uri))
            } catch (_: Exception) {
                held.forEach { ParcelFileDescriptor.adoptFd(it).close() }
                throw IllegalStateException("$index")
            }
        }
        return held
    }

    /** A number under which the engine can read the file at any place, without a copy. */
    private fun hold(address: String): Int {
        val uri = Uri.parse(address)
        val file = contentResolver.openFileDescriptor(uri, "r") ?: throw IllegalStateException("gone")
        if (file.statSize >= 0) return file.detachFd()
        // Some clouds only offer a stream; it has to be complete before it can be sent.
        file.close()
        val copy = File.createTempFile("stream", null, cacheDir)
        contentResolver.openInputStream(uri)!!.use { from -> copy.outputStream().use { from.copyTo(it) } }
        val number = ParcelFileDescriptor.open(copy, ParcelFileDescriptor.MODE_READ_ONLY).detachFd()
        // The content lives until the number is given back.
        copy.delete()
        return number
    }

    // Shared from other apps

    private fun takeShared(intent: Intent?) {
        val several = intent?.action == Intent.ACTION_SEND_MULTIPLE
        if (intent == null || (!several && intent.action != Intent.ACTION_SEND)) return
        @Suppress("DEPRECATION")
        val uris = if (several) {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: arrayListOf()
        } else {
            listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }
        // Another app must not make us send our own private files.
        val foreign = uris.filter { it.scheme == "content" && it.authority?.startsWith(packageName) != true }
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        if (foreign.isNotEmpty()) {
            work.execute {
                val picks = foreign.map { runCatching { describe(it) }.getOrNull() }.filterNotNull()
                main.post { tell("files", picks) }
            }
        } else if (!text.isNullOrEmpty()) {
            tell("text", text)
        }
    }

    private fun tell(event: String, value: Any) {
        if (ready) channel.invokeMethod(event, value) else waiting.add(event to value)
    }

    // Received files

    private fun open(target: String, result: MethodChannel.Result) {
        if (target.startsWith("content:")) return result.success(view(Uri.parse(target), null))
        val file = File(target)
        if (file.isDirectory) return result.success(reveal(file))
        if (!file.exists()) return result.success(false)
        if (file.extension.lowercase() in setOf("apk", "apks")) {
            return slowly(result) { install(this, file) }
        }
        // The system gives every file it knows an address that other apps may read.
        MediaScannerConnection.scanFile(applicationContext, arrayOf(file.path), null) { _, uri ->
            main.post { result.success(uri != null && view(uri, file.extension)) }
        }
    }

    private fun view(uri: Uri, ending: String?): Boolean = runCatching {
        val type = contentResolver.getType(uri)
            ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(ending?.lowercase() ?: "")
            ?: "*/*"
        startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }.isSuccess

    private fun reveal(path: File): Boolean {
        val folder = if (path.isDirectory) path else path.parentFile
        if (folder == null || !folder.exists()) return false
        val storage = Environment.getExternalStorageDirectory().path
        val id = "primary:" + folder.path.removePrefix(storage).trimStart('/')
        val uri = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", id)
        val show = Intent(Intent.ACTION_VIEW).setDataAndType(uri, Document.MIME_TYPE_DIR)
        return runCatching { startActivity(show) }.isSuccess ||
            runCatching { startActivity(Intent("android.intent.action.VIEW_DOWNLOADS")) }.isSuccess
    }

    // Permissions

    private fun askPermissions(result: MethodChannel.Result) {
        val wanted = buildList {
            if (Build.VERSION.SDK_INT <= 29) add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
        }.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (wanted.isEmpty() || asking != null) return result.success(null)
        asking = result
        requestPermissions(wanted.toTypedArray(), ASK)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, answers: IntArray) {
        super.onRequestPermissionsResult(code, permissions, answers)
        if (code != ASK) return
        asking?.success(null)
        asking = null
    }

    // Sending installed apps

    private fun parts(app: ApplicationInfo) = listOf(app.sourceDir) + (app.splitSourceDirs ?: emptyArray())

    private fun apps(): List<Map<String, Any>> = packageManager.getInstalledApplications(0)
        .filter { packageManager.getLaunchIntentForPackage(it.packageName) != null }
        .filter { it.flags and ApplicationInfo.FLAG_SYSTEM == 0 || it.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP != 0 }
        .map { app ->
            mapOf(
                "id" to app.packageName,
                "title" to app.loadLabel(packageManager).toString(),
                "size" to parts(app).sumOf { File(it).length() },
            )
        }
        .sortedBy { (it["title"] as String).lowercase() }

    private fun icon(id: String): ByteArray {
        val icon = packageManager.getApplicationIcon(id)
        val bitmap = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
        icon.setBounds(0, 0, 96, 96)
        icon.draw(Canvas(bitmap))
        return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }

    /** One file is an .apk. An app in several parts becomes an .apks, which the other phone installs as a whole. */
    private fun pack(id: String): Map<String, Any> {
        val app = packageManager.getApplicationInfo(id, 0)
        val title = app.loadLabel(packageManager).toString().replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val parts = parts(app).map(::File)
        if (parts.size == 1) {
            return mapOf("path" to parts[0].path, "name" to "$title.apk", "size" to parts[0].length())
        }
        val folder = File(cacheDir, "apps").apply { mkdirs() }
        folder.listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 86_400_000 }?.forEach { it.delete() }
        val target = File(folder, "$title.apks")
        ZipOutputStream(target.outputStream().buffered(1 shl 20)).use { zip ->
            // The parts are compressed already.
            zip.setLevel(Deflater.NO_COMPRESSION)
            parts.forEach { part ->
                zip.putNextEntry(ZipEntry(part.name))
                part.inputStream().use { it.copyTo(zip, 1 shl 20) }
                zip.closeEntry()
            }
        }
        return mapOf("path" to target.path, "name" to target.name, "size" to target.length())
    }

    companion object {
        private const val PICK = 1
        private const val PICK_FOLDER = 2
        private const val ASK = 3
        const val QUESTION = 2
        var isOpen = false

        // These outlive the screen.
        private var pages: FlutterEngine? = null
        private val work = Executors.newFixedThreadPool(2)
        private val main = Handler(Looper.getMainLooper())
        private var picking: MethodChannel.Result? = null
        private var asking: MethodChannel.Result? = null
        private val waiting = ArrayList<Pair<String, Any>>()
        private var ready = false
        private var multicast: WifiManager.MulticastLock? = null
    }
}
