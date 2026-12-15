package nl.jknaapen.fladder.updates

import android.content.Context
import androidx.annotation.Keep
import androidx.work.WorkerParameters

// WorkManager persists the class name. Let already queued updates finish after an app upgrade.
@Keep
class AndroidUpdateWorker(context: Context, parameters: WorkerParameters) :
    com.jim608.jms.updates.AndroidUpdateWorker(context, parameters)
