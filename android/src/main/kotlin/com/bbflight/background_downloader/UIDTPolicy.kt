package com.bbflight.background_downloader

/** User-initiated transfers need an immediate start and a running notification. */
internal fun useUIDT(api: Int, priority: Int, delayMs: Long, running: Boolean) =
    api >= 34 && priority == 0 && delayMs == 0L && running

/** JobScheduler retains the active mapping across process restarts. A hash alone
 * is insufficient because scheduling the same integer replaces the first job. */
internal fun uidtJobId(taskId: String, pending: Map<Int, String?>): Int {
    pending.entries.firstOrNull { it.value == taskId }?.let { return it.key }
    var id = taskId.hashCode()
    while (id == 0 || id in pending) id = if (id == Int.MAX_VALUE) Int.MIN_VALUE else id + 1
    return id
}
