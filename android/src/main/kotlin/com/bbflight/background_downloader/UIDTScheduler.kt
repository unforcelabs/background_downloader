package com.bbflight.background_downloader

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.os.PersistableBundle
import androidx.annotation.RequiresApi
import kotlinx.serialization.json.Json

@RequiresApi(34)
internal object UIDTScheduler {
    private const val namespace = "com.bbflight.background_downloader.uidt"

    // Include jobs from earlier plugin versions that used the default namespace.
    fun pending(context: Context): List<Pair<JobScheduler, JobInfo>> {
        val service = ComponentName(context, UIDTJobService::class.java)
        val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
        return listOf(scheduler.forNamespace(namespace), scheduler).flatMap { owner ->
            owner.allPendingJobs.filter { it.service == service }.map { owner to it }
        }
    }

    // Allocate and submit as one operation even when multiple engines enqueue.
    @Synchronized
    fun schedule(context: Context, task: Task, extras: PersistableBundle, wifi: Boolean): Boolean {
        val owner = (context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler).forNamespace(namespace)
        val active = pending(context)
        val ids = active.associate { (_, info) ->
            info.id to runCatching {
                Json.decodeFromString<Task>(requireNotNull(info.extras.getString(TaskWorker.keyTask))).taskId
            }.getOrNull()
        }
        val id = uidtJobId(task.taskId, ids)
        val builder = JobInfo.Builder(id, ComponentName(context, UIDTJobService::class.java))
            .setUserInitiated(true)
            .setRequiredNetworkType(if (wifi) JobInfo.NETWORK_TYPE_UNMETERED else JobInfo.NETWORK_TYPE_ANY)
            .setExtras(extras)
        if (task.isUploadTask()) {
            task.headers.entries.firstOrNull { it.key.equals("content-length", ignoreCase = true) }
                ?.value?.toLongOrNull()?.takeIf { it > 0 }
                ?.let { builder.setEstimatedNetworkBytes(0, it) }
        }
        // A legacy job with the same task ID still owns the transfer.
        val existing = active.firstOrNull { it.second.id == id }?.first
        return (existing ?: owner).schedule(builder.build()) == JobScheduler.RESULT_SUCCESS
    }
}
