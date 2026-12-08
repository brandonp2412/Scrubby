package app.scrubby.scrubby

import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onStart() {
        super.onStart()
        KeepAliveReceiver.cancel(this)
    }

    override fun onStop() {
        KeepAliveReceiver.schedule(this)
        super.onStop()
    }
}
