package com.brazeproject

import android.content.Intent
import android.os.Bundle
import android.util.Log
import android.widget.Toast
import com.braze.reactbridge.BrazeReactUtils
import com.braze.support.BrazeLogger.getBrazeLogTag
import com.facebook.react.ReactActivity
import com.facebook.react.ReactActivityDelegate
import com.facebook.react.defaults.DefaultReactActivityDelegate

class MainActivity : ReactActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Capture push notification payload for cold start deep links.
        // This must be called before React Native initializes to capture the initial Intent data.
        // See Braze.getInitialPushPayload() in JavaScript.
        BrazeReactUtils.populateInitialPushPayloadFromIntent(intent)

        intent.data?.let { data ->
            Toast.makeText(this, "Activity opened by deep link: $data", Toast.LENGTH_LONG).show()
            Log.i(TAG, "Deep link is $data")
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
    }

    /**
     * Returns the name of the main component registered from JavaScript. This is used to schedule
     * rendering of the component.
     */
    override fun getMainComponentName(): String  = "BrazeProject"

    override fun createReactActivityDelegate(): ReactActivityDelegate =
        DefaultReactActivityDelegate(this, mainComponentName)

    companion object {
        private val TAG = getBrazeLogTag(MainActivity::class.java)
    }
}
