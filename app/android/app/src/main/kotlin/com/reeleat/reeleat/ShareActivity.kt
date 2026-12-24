package com.reeleat.reeleat

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode

/**
 * 인스타그램의 공유 목록에서 ReelEat 을 고르면 열린다.
 * 보던 화면이 비치도록 바탕이 투명하고, 공유된 글은 시작 주소로 Flutter 에 넘긴다.
 */
class ShareActivity : FlutterActivity() {
    override fun getInitialRoute(): String {
        val text = intent?.takeIf { it.action == Intent.ACTION_SEND }
            ?.getStringExtra(Intent.EXTRA_TEXT)
            .orEmpty()
            .take(2000)
        return "/share?text=" + Uri.encodeComponent(text)
    }

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent
}
