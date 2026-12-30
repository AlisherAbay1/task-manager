package com.skilltimer.skill_timer

import android.app.job.JobParameters
import android.app.job.JobService

/** Android запускает это сам, когда появилась сеть. */
class SyncJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        // Если не вышло, Android повторит позже, каждый раз реже.
        Phone.of(this).wake { sent -> jobFinished(params, !sent) }
        return true
    }

    override fun onStopJob(params: JobParameters) = true
}
