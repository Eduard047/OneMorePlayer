package app.onemore.player.ui.library

import android.annotation.SuppressLint
import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Parcelable
import android.provider.MediaStore
import android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import app.onemore.player.App
import app.onemore.player.R
import app.onemore.player.core.Access
import app.onemore.player.core.LibraryLogic
import app.onemore.player.core.ProgressKey
import app.onemore.player.core.ResumeRules
import app.onemore.player.core.SortOrder
import app.onemore.player.core.VideoItem
import app.onemore.player.core.formatTime
import app.onemore.player.core.permissionDialogBlocked
import app.onemore.player.core.videoAccess
import app.onemore.player.data.LaunchGuard
import app.onemore.player.data.Record
import app.onemore.player.data.ThumbnailLoader
import app.onemore.player.data.shareReport
import app.onemore.player.graph
import app.onemore.player.ui.common.BackHandling
import app.onemore.player.ui.common.MATCH
import app.onemore.player.ui.common.NoticeLine
import app.onemore.player.ui.common.PanelHost
import app.onemore.player.ui.common.isTablet
import app.onemore.player.ui.common.Sheet
import app.onemore.player.ui.common.WRAP
import app.onemore.player.ui.common.accent
import app.onemore.player.ui.common.bold
import app.onemore.player.ui.common.column
import app.onemore.player.ui.common.dp
import app.onemore.player.ui.common.frame
import app.onemore.player.ui.common.iconButton
import app.onemore.player.ui.common.label
import app.onemore.player.ui.common.linear
import app.onemore.player.ui.common.margins
import app.onemore.player.ui.common.padForSystemBars
import app.onemore.player.ui.common.pillButton
import app.onemore.player.ui.common.ripple
import app.onemore.player.ui.common.rounded
import app.onemore.player.ui.common.row
import app.onemore.player.ui.common.singleLine
import app.onemore.player.ui.common.sizeText
import app.onemore.player.ui.common.textLocale
import app.onemore.player.ui.common.useAppLanguage
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.safe.SafeActivity
import app.onemore.player.ui.settings.SettingsActivity
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** The start screen: videos and folders from MediaStore. */
class LibraryActivity : Activity() {
    private lateinit var thumbnails: ThumbnailLoader
    private lateinit var adapter: LibraryAdapter
    private lateinit var panels: PanelHost
    private lateinit var back: BackHandling

    private lateinit var title: TextView
    private lateinit var backButton: View
    private lateinit var searchField: EditText
    private lateinit var searchButton: View
    private lateinit var sortButton: View
    private lateinit var tabs: LinearLayout
    private lateinit var videosTab: TextView
    private lateinit var foldersTab: TextView
    private lateinit var partialBanner: LinearLayout
    private lateinit var crashBanner: LinearLayout
    private lateinit var list: ListView
    private lateinit var message: LinearLayout
    private lateinit var spinner: ProgressBar
    private lateinit var body: FrameLayout

    private var videos: List<VideoItem> = emptyList()
    private var records: Map<String, Record> = emptyMap()
    private var access = Access.NONE
    private var rationaleBeforeRequest = false
    private var loaded = false
    private var foldersSelected = false
    private var folderId: Long? = null
    private var searching = false
    private var generation = 0
    private var listState: Parcelable? = null

    /** The latest prepared list, and the number of the preparation that may replace it. */
    private var listing: Listing? = null
    @Volatile private var preparation = 0
    private var toTop = false
    private var openedName = ""

    private val reloadLater = Runnable { reload() }
    private val observer by lazy {
        object : ContentObserver(graph.main) {
            override fun onChange(selfChange: Boolean) {
                // Imports and downloads report many changes in a row.
                graph.main.removeCallbacks(reloadLater)
                graph.main.postDelayed(reloadLater, 300)
            }
        }
    }

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        useAppLanguage()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Before anything else of the library, which is what may be crashing.
        val guard = (application as App).launchGuard
        if (guard.tripped && !intent.getBooleanExtra(EXTRA_ANYWAY, false)) {
            startActivity(Intent(this, SafeActivity::class.java))
            finish()
            return
        }
        // Not again on a rotation: a crash hours later is not one at launch.
        if (guard.starting()) graph.main.postDelayed(guard::survived, LaunchGuard.EARLY_MS)
        if (graph.reports.takeNewCrash()) graph.crashOffer = true
        thumbnails = ThumbnailLoader(graph.thumbnails, graph.thumbnailWorker) { graph.main.post(it) }
        adapter = LibraryAdapter(this, thumbnails, ::entry)
        setContentView(buildViews())
        back = BackHandling(this) { closeTopLayer() }
        panels.onVisibilityChanged = { updateBack() }
        if (savedInstanceState != null) {
            rationaleBeforeRequest = savedInstanceState.getBoolean(STATE_RATIONALE)
            foldersSelected = savedInstanceState.getBoolean(STATE_FOLDERS)
            if (savedInstanceState.containsKey(STATE_FOLDER)) folderId = savedInstanceState.getLong(STATE_FOLDER)
            savedInstanceState.getString(STATE_QUERY)?.let {
                openSearch(focus = false)
                searchField.setText(it)
            }
            @Suppress("DEPRECATION")
            listState = savedInstanceState.getParcelable(STATE_LIST)
        }
        updateBack()
    }

    private fun buildViews(): View {
        backButton = iconButton(R.drawable.ic_back, R.string.back) { closeTopLayer() }
        title = label("", 22f).bold().singleLine()
        if (Build.VERSION.SDK_INT >= 28) title.isAccessibilityHeading = true
        searchField = EditText(this)
        searchField.hint = getString(R.string.search_hint)
        searchField.inputType = InputType.TYPE_CLASS_TEXT
        searchField.imeOptions = EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        searchField.setTextColor(getColor(R.color.text))
        searchField.setHintTextColor(getColor(R.color.text_secondary))
        searchField.maxLines = 1
        searchField.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = show()
            override fun afterTextChanged(s: Editable?) = Unit
        })
        searchButton = iconButton(R.drawable.ic_search, R.string.search) { openSearch(focus = true) }
        sortButton = iconButton(R.drawable.ic_sort, R.string.sort) { sortSheet() }
        val settings = iconButton(R.drawable.ic_settings, R.string.settings) {
            startActivity(Intent(this, SettingsActivity::class.java))
        }
        val bar = row(backButton, title, searchField, searchButton, sortButton, settings)
        bar.setPadding(dp(8), dp(4), dp(4), dp(4))
        bar.minimumHeight = dp(56)
        title.layoutParams = linear(0, WRAP, 1f).margins(left = dp(8))
        searchField.layoutParams = linear(0, dp(48), 1f)
        searchField.visibility = View.GONE

        videosTab = tab(R.string.tab_videos) { selectTab(false) }
        foldersTab = tab(R.string.tab_folders) { selectTab(true) }
        tabs = row(videosTab, foldersTab)
        tabs.setPadding(dp(12), 0, dp(12), dp(4))

        val partialText = label(getString(R.string.partial_text), 13f, getColor(R.color.text_secondary))
        val more = label(getString(R.string.select_more), 14f, accent).bold()
        more.gravity = Gravity.CENTER
        more.minHeight = dp(48)
        more.setPadding(dp(12), 0, dp(12), 0)
        more.background = ripple(null, dp(24))
        more.isClickable = true
        more.setOnClickListener { requestAccess() }
        partialBanner = row(partialText, more)
        partialBanner.setPadding(dp(16), 0, dp(8), 0)
        partialText.layoutParams = linear(0, WRAP, 1f)

        crashBanner = crashNotice()

        list = ListView(this)
        list.divider = null
        list.selector = android.graphics.drawable.ColorDrawable(0)
        list.clipToPadding = false
        list.setPadding(dp(7), 0, dp(7), dp(8))
        list.adapter = adapter

        message = column()
        message.gravity = Gravity.CENTER
        message.setPadding(dp(32), dp(16), dp(32), dp(16))
        spinner = ProgressBar(this)

        body = FrameLayout(this)
        body.addView(list, frame(MATCH, MATCH))
        body.addView(message, frame(MATCH, MATCH))
        body.addView(spinner, frame(dp(48), dp(48), Gravity.CENTER))
        body.addOnLayoutChangeListener { _, left, _, right, _, oldLeft, _, oldRight, _ ->
            // The column count follows the width: rotation, folding, split screen.
            if (right - left != oldRight - oldLeft) body.post { render() }
        }

        val content = column(bar, crashBanner, tabs, partialBanner, body)
        bar.layoutParams = linear(MATCH, WRAP)
        crashBanner.layoutParams = linear(MATCH, WRAP).margins(left = dp(12), right = dp(12), bottom = dp(8))
        tabs.layoutParams = linear(MATCH, WRAP)
        partialBanner.layoutParams = linear(MATCH, WRAP)
        body.layoutParams = linear(MATCH, 0, 1f)
        content.setBackgroundColor(getColor(R.color.black))
        content.padForSystemBars()

        panels = PanelHost(this)
        val root = FrameLayout(this)
        root.addView(content, frame(MATCH, MATCH))
        root.addView(panels, frame(MATCH, MATCH))
        return root
    }

    /** One quiet line after a crash. It sends nothing: it only opens the share sheet. */
    private fun crashNotice(): LinearLayout {
        val text = label(getString(R.string.crash_notice), 14f)
        text.setPadding(0, dp(8), 0, dp(8))
        val share = label(getString(R.string.report_share), 14f, accent).bold()
        share.gravity = Gravity.CENTER
        share.minHeight = dp(48)
        share.setPadding(dp(8), 0, dp(8), 0)
        share.background = ripple(null, dp(24))
        share.isClickable = true
        share.isFocusable = true
        share.setOnClickListener {
            val report = graph.reports.lastCrash()
            if (report == null || shareReport(this, report)) {
                dismissCrashNotice()
            } else {
                Toast.makeText(this, R.string.share_failed, Toast.LENGTH_SHORT).show()
            }
        }
        val close = iconButton(R.drawable.ic_close, R.string.close) { dismissCrashNotice() }
        val banner = column(NoticeLine(this, text, share, close))
        banner.background = rounded(getColor(R.color.surface), dp(16))
        banner.setPadding(dp(16), 0, dp(4), 0)
        banner.visibility = if (graph.crashOffer) View.VISIBLE else View.GONE
        return banner
    }

    private fun dismissCrashNotice() {
        graph.crashOffer = false
        crashBanner.visibility = View.GONE
    }

    private fun tab(text: Int, onClick: () -> Unit): TextView {
        val view = pillButton(getString(text), false) { onClick() }
        view.layoutParams = linear(WRAP, dp(48)).margins(right = dp(8))
        return view
    }

    override fun onStart() {
        super.onStart()
        contentResolver.registerContentObserver(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, observer)
    }

    override fun onResume() {
        super.onResume()
        graph.settings.pendingClipMessage?.let {
            graph.settings.pendingClipMessage = null
            Toast.makeText(this, it, Toast.LENGTH_LONG).show()
        }
        reload()
    }

    override fun onStop() {
        super.onStop()
        contentResolver.unregisterContentObserver(observer)
        graph.main.removeCallbacks(reloadLater)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(STATE_RATIONALE, rationaleBeforeRequest)
        outState.putBoolean(STATE_FOLDERS, foldersSelected)
        folderId?.let { outState.putLong(STATE_FOLDER, it) }
        if (searching) outState.putString(STATE_QUERY, searchField.text.toString())
        outState.putParcelable(STATE_LIST, list.onSaveInstanceState())
    }

    // region permissions

    private fun granted(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun currentAccess(): Access = videoAccess(
        Build.VERSION.SDK_INT,
        readVideo = Build.VERSION.SDK_INT >= 33 && granted(Manifest.permission.READ_MEDIA_VIDEO),
        userSelected = Build.VERSION.SDK_INT >= 34 && granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED),
        readStorage = granted(Manifest.permission.READ_EXTERNAL_STORAGE),
    )

    private fun requestAccess() {
        val wanted = when {
            Build.VERSION.SDK_INT >= 34 -> arrayOf(
                Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
            )
            Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_VIDEO)
            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        rationaleBeforeRequest = shouldShowRequestPermissionRationale(wanted.first())
        requestPermissions(wanted, REQUEST_ACCESS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_ACCESS) return
        reload()
        // Both are empty when the request was interrupted rather than answered.
        if (access != Access.NONE || permissions.isEmpty() || grantResults.isEmpty()) return
        val rationale = shouldShowRequestPermissionRationale(permissions.first())
        val settings = graph.settings
        if (permissionDialogBlocked(settings.videoAccessRefused, rationaleBeforeRequest, rationale)) openAppSettings()
        if (rationaleBeforeRequest || rationale) settings.videoAccessRefused = true
    }

    private fun openAppSettings() {
        val intent = Intent(ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
        runCatching { startActivity(intent) }
    }

    // endregion

    // region loading

    private fun reload() {
        access = currentAccess()
        // Once allowed, an old refusal says nothing about the next dialog.
        if (access != Access.NONE && graph.settings.videoAccessRefused) graph.settings.videoAccessRefused = false
        if (access == Access.NONE) {
            videos = emptyList()
            listing = null
            loaded = true
            show()
            return
        }
        val mine = ++generation
        val graph = graph
        if (!loaded) show()
        graph.io.execute {
            val found = graph.videos.all()
            val stored = matchRecords(found, graph.store.all(), graph.store.aliases())
            graph.main.post {
                if (mine != generation || isDestroyed) return@post
                videos = found
                records = stored
                loaded = true
                graph.readOldRecords()
                show()
            }
        }
    }

    // endregion

    // region showing

    private val query: String get() = if (searching) searchField.text.toString() else ""

    /**
     * Brings the bar up to date at once and has the list prepared in the background: thousands of
     * videos must not hold up the screen.
     */
    private fun show() {
        if (!::list.isInitialized) return
        header()
        val mine = ++preparation
        if (!loaded || access == Access.NONE) {
            render()
            return
        }
        val videos = videos
        val records = records
        val previous = listing
        val request = ListRequest(graph.settings.sortOrder, foldersSelected, folderId, searching, query)
        val graph = graph
        graph.io.execute {
            // A newer request has already replaced this one, as while a word is being typed.
            if (mine != preparation) return@execute
            val prepared = prepareListing(videos, records, request)
            // Compared here as well, so that an unchanged library costs the screen nothing.
            val next = if (prepared == previous) previous else prepared
            graph.main.post {
                if (mine != preparation || isDestroyed) return@post
                listing = next
                // The folder emptied while we were away.
                if (request.folderId != null && next?.folderId == null) {
                    folderId = null
                    updateBack()
                }
                header()
                render()
            }
        }
    }

    private fun header() {
        val inFolder = folderId != null
        val name = listing?.takeIf { it.folderId == folderId }?.folderName ?: openedName
        title.text = if (inFolder) name.ifEmpty { getString(R.string.folder_root) } else getString(R.string.app_name)
        title.visibility = if (searching) View.GONE else View.VISIBLE
        backButton.visibility = if (inFolder || searching) View.VISIBLE else View.GONE
        searchButton.visibility = if (searching || access == Access.NONE) View.GONE else View.VISIBLE
        sortButton.visibility = if (access == Access.NONE) View.GONE else View.VISIBLE
        tabs.visibility = if (inFolder || searching || access == Access.NONE) View.GONE else View.VISIBLE
        partialBanner.visibility = if (access == Access.PARTIAL) View.VISIBLE else View.GONE
        mark(videosTab, !foldersSelected)
        mark(foldersTab, foldersSelected)
    }

    /** Puts the prepared list on screen, keeping the place in it. */
    private fun render() {
        if (!::list.isInitialized) return
        val listing = listing
        spinner.visibility = if (loaded && (listing != null || access == Access.NONE)) View.GONE else View.VISIBLE
        val grid = listing?.grid.orEmpty()
        renderMessage(empty = access == Access.NONE || listing != null && grid.isEmpty())
        list.visibility = if (grid.isEmpty()) View.GONE else View.VISIBLE
        val width = body.width - list.paddingLeft - list.paddingRight
        if (listing == null || width <= 0) return
        val columns = (width / dp(if (isTablet) MIN_TABLET_CARD_DP else MIN_CARD_DP)).coerceIn(2, 8)

        // Videos that arrive or go away above must not move what is being looked at.
        val request = listing.request
        val first = list.firstVisiblePosition
        val child = list.getChildAt(0)
        val changed = shown !== listing
        val anchor = if (changed && !toTop && shown?.request == request && child != null) adapter.keyAt(first) else null
        val offset = if (child != null) child.top - list.paddingTop else 0
        shown = listing
        adapter.submit(listing.strip, listing.grid, columns, width)
        if (anchor != null && (first > 0 || offset < 0)) {
            val row = adapter.rowOf(anchor)
            if (row >= 0) list.setSelectionFromTop(row, offset)
        }
        if (toTop) {
            toTop = false
            list.setSelection(0)
        }
        listState?.takeIf { grid.isNotEmpty() }?.let {
            list.onRestoreInstanceState(it)
            listState = null
        }
    }

    private var shown: Listing? = null

    private fun mark(tab: TextView, selected: Boolean) {
        tab.isSelected = selected
        tab.setTextColor(getColor(if (selected) R.color.on_accent else R.color.text))
        tab.background = ripple(app.onemore.player.ui.common.rounded(if (selected) accent else 0x22FFFFFF, dp(24)), dp(24))
    }

    private fun renderMessage(empty: Boolean) {
        message.removeAllViews()
        message.visibility = if (empty) View.VISIBLE else View.GONE
        if (!empty) return
        when {
            access == Access.NONE -> {
                addMessage(R.string.no_access_title, R.string.no_access_text)
                addButton(R.string.grant, filled = true) { requestAccess() }
                addButton(R.string.open_settings, filled = false) { openAppSettings() }
            }
            searching -> addMessage(R.string.nothing_found, null)
            access == Access.PARTIAL -> {
                // The same offer in the banner above would be one too many.
                partialBanner.visibility = View.GONE
                addMessage(R.string.partial_empty_title, R.string.partial_empty_text)
                addButton(R.string.select_more, filled = true) { requestAccess() }
            }
            else -> addMessage(R.string.empty_title, R.string.empty_text)
        }
    }

    private fun addMessage(heading: Int, text: Int?) {
        val top = label(getString(heading), 20f).bold()
        top.gravity = Gravity.CENTER
        message.addView(top, linear(MATCH, WRAP))
        if (text != null) {
            val explanation = label(getString(text), 15f, getColor(R.color.text_secondary))
            explanation.gravity = Gravity.CENTER
            explanation.maxWidth = dp(360)
            message.addView(explanation, linear(WRAP, WRAP).margins(top = dp(8)))
        }
    }

    private fun addButton(text: Int, filled: Boolean, onClick: () -> Unit) {
        message.addView(pillButton(getString(text), filled) { onClick() }, linear(WRAP, WRAP).margins(top = dp(16)))
    }

    private fun entry(tile: Tile, continuing: Boolean): Entry = when (tile) {
        is VideoTile -> videoEntry(tile.video, tile.record, continuing)
        is FolderTile -> folderEntry(tile)
    }

    private fun videoEntry(video: VideoItem, record: Record?, continuing: Boolean): Entry {
        val duration = video.durationMs.takeIf { it > 0 } ?: record?.durationMs ?: 0
        val watched = record?.watched == true
        val position = record?.positionMs ?: 0
        val subtitle = if (continuing) {
            formatTime(position) + " / " + formatTime(duration)
        } else {
            listOfNotNull(
                video.sizeBytes.takeIf { it > 0 }?.let { sizeText(it) },
                video.addedSec.takeIf { it > 0 }?.let { shortDate(it) },
            ).joinToString(" · ")
        }
        val model = CardModel(
            thumbnailUri = video.uri,
            title = video.title,
            subtitle = subtitle,
            duration = if (duration > 0) formatTime(duration) else "",
            progress = ResumeRules.progressFraction(position, duration, watched),
            isNew = LibraryLogic.isNew(video, record != null, graph.clock.wallMs() / 1000),
        )
        return Entry(model, onClick = { play(video) }, onLongClick = { videoSheet(video) })
    }

    private fun folderEntry(folder: FolderTile): Entry {
        val model = CardModel(
            thumbnailUri = folder.cover,
            title = folder.name.ifEmpty { getString(R.string.folder_root) },
            subtitle = resources.getQuantityString(R.plurals.videos_count, folder.count, folder.count),
            isFolder = true,
        )
        return Entry(model, onClick = { openFolder(folder) })
    }

    // One formatter: the grid formats a date for every video each time it is rebuilt.
    private val dateFormat by lazy { SimpleDateFormat(getString(R.string.date_pattern), textLocale) }

    private val dayFormat by lazy { SimpleDateFormat(getString(R.string.day_pattern), textLocale) }
    private val yearFormat by lazy { SimpleDateFormat("yyyy", Locale.ROOT) }

    private fun date(seconds: Long): String = dateFormat.format(Date(seconds * 1000))

    /** On a card the year is said only when it is not this one. */
    private fun shortDate(seconds: Long): String {
        val added = Date(seconds * 1000)
        val thisYear = yearFormat.format(added) == yearFormat.format(Date(graph.clock.wallMs()))
        return if (thisYear) dayFormat.format(added) else dateFormat.format(added)
    }

    // endregion

    // region actions

    /** The queue is the video's folder, in the order it is being shown in. */
    private fun play(video: VideoItem) {
        val graph = graph
        graph.handoff = LibraryLogic.sort(videos.filter { it.folderId == video.folderId }, graph.settings.sortOrder)
        startActivity(PlayerActivity.intent(this, video))
    }

    private fun selectTab(folders: Boolean) {
        if (foldersSelected == folders) return
        foldersSelected = folders
        toTop = true
        show()
    }

    private fun openFolder(folder: FolderTile) {
        folderId = folder.id
        openedName = folder.name
        toTop = true
        updateBack()
        show()
    }

    private fun openSearch(focus: Boolean) {
        searching = true
        searchField.visibility = View.VISIBLE
        updateBack()
        show()
        if (focus) {
            searchField.requestFocus()
            getSystemService(InputMethodManager::class.java)?.showSoftInput(searchField, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    private fun closeSearch() {
        searching = false
        searchField.setText("")
        searchField.visibility = View.GONE
        getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(searchField.windowToken, 0)
        updateBack()
        show()
    }

    private fun closeTopLayer() {
        when {
            panels.isOpen -> panels.close()
            searching -> closeSearch()
            folderId != null -> {
                folderId = null
                updateBack()
                show()
            }
        }
    }

    private fun updateBack() {
        back.active = panels.isOpen || searching || folderId != null
    }

    /** Only reached before Android 13; newer versions use the callback in [BackHandling]. */
    @SuppressLint("GestureBackNavigation")
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        @Suppress("DEPRECATION")
        if (!back.onBackPressed()) super.onBackPressed()
    }

    private fun sortSheet() {
        val names = mapOf(
            SortOrder.DATE to R.string.sort_date,
            SortOrder.NAME to R.string.sort_name,
            SortOrder.SIZE to R.string.sort_size,
            SortOrder.DURATION to R.string.sort_duration,
        )
        panels.show(
            Sheet(this, getString(R.string.sort)) {
                for ((order, name) in names) {
                    item(getString(name), checked = graph.settings.sortOrder == order) {
                        graph.settings.sortOrder = order
                        panels.close()
                        show()
                    }
                }
            },
        )
    }

    private fun videoSheet(video: VideoItem) {
        panels.show(
            Sheet(this, video.title) {
                item(getString(R.string.mark_watched), R.drawable.ic_check) {
                    markWatched(video)
                    panels.close()
                }
                item(getString(R.string.reset_progress), R.drawable.ic_replay_10, enabled = records[video.uri] != null) {
                    resetProgress(video)
                    panels.close()
                }
                item(getString(R.string.share), R.drawable.ic_share) {
                    panels.close()
                    share(video)
                }
                item(getString(R.string.details), R.drawable.ic_info) { detailsSheet(video) }
            },
        )
    }

    private fun detailsSheet(video: VideoItem) {
        val record = records[video.uri]
        panels.show(
            Sheet(this, getString(R.string.details)) {
                note(getString(R.string.detail_name, video.name))
                note(getString(R.string.detail_folder, video.folderName.ifEmpty { getString(R.string.folder_root) }))
                if (video.sizeBytes > 0) note(getString(R.string.detail_size, sizeText(video.sizeBytes)))
                if (video.durationMs > 0) note(getString(R.string.detail_duration, formatTime(video.durationMs)))
                if (video.width > 0 && video.height > 0) {
                    note(getString(R.string.detail_resolution, video.width, video.height))
                }
                if (video.addedSec > 0) note(getString(R.string.detail_added, date(video.addedSec)))
                if (record != null && record.positionMs > 0) {
                    note(getString(R.string.detail_position, formatTime(record.positionMs)))
                }
            },
        )
    }

    private fun markWatched(video: VideoItem) {
        val old = records[video.uri]
        val record = Record(
            key = old?.key ?: ProgressKey.of(video.uri, video.name, video.sizeBytes),
            uri = video.uri,
            name = video.name,
            sizeBytes = video.sizeBytes,
            durationMs = video.durationMs,
            positionMs = 0,
            furthestMs = video.durationMs,
            watched = true,
            playedAt = old?.playedAt ?: 0,
            subtitleUri = old?.subtitleUri,
            subtitleShiftMs = old?.subtitleShiftMs ?: 0,
        )
        val graph = graph
        graph.io.execute { graph.store.save(record) }
        reload()
    }

    private fun resetProgress(video: VideoItem) {
        val key = records[video.uri]?.key ?: return
        val graph = graph
        graph.io.execute { graph.store.delete(key) }
        reload()
    }

    private fun share(video: VideoItem) {
        val send = Intent(Intent.ACTION_SEND)
            .setType("video/*")
            .putExtra(Intent.EXTRA_STREAM, Uri.parse(video.uri))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val chooser = Intent.createChooser(send, getString(R.string.share))
        runCatching { startActivity(chooser) }.onFailure {
            android.widget.Toast.makeText(this, R.string.share_failed, android.widget.Toast.LENGTH_SHORT).show()
        }
    }

    // endregion

    companion object {
        /** "Open the app" on the screen shown after crashes. */
        const val EXTRA_ANYWAY = "anyway"

        private const val REQUEST_ACCESS = 1
        private const val MIN_CARD_DP = 150
        private const val MIN_TABLET_CARD_DP = 240
        private const val STATE_RATIONALE = "rationale_before_request"
        private const val STATE_FOLDERS = "folders"
        private const val STATE_FOLDER = "folder"
        private const val STATE_QUERY = "query"
        private const val STATE_LIST = "list"
    }
}
