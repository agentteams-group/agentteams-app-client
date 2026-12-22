package org.agentteams.wear

import android.app.*
import android.app.job.*
import android.content.*
import kotlinx.coroutines.*
import org.agentteams.mobile.SessionVault
import org.agentteams.mobile.core.ApiClient

internal fun Board.alertKeys() = items.filter { it.alert }.map { it.key }.toSet()

class Reminders : JobService() {
    companion object {
        const val ID = 702
        fun toggle(context: Context, board: Board, enabled: Boolean): Boolean {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (!enabled) {
                scheduler.cancel(ID)
                context.getSystemService(NotificationManager::class.java).cancel(ID)
                return true
            }
            context.getSharedPreferences("alerts", 0).edit().putStringSet("seen", board.alertKeys()).apply()
            val job = JobInfo.Builder(ID, ComponentName(context, Reminders::class.java))
                .setPersisted(true).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(15 * 60_000L).build()
            return scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS
        }
    }

    private var job: Job? = null
    override fun onStartJob(params: JobParameters): Boolean {
        job = CoroutineScope(Dispatchers.IO).launch {
            try {
                val vault = SessionVault(applicationContext)
                val s = vault.load() ?: return@launch
                val board = ApiClient().board(s)
                val prefs = getSharedPreferences("alerts", 0)
                val current = board.alertKeys()
                val added = current - prefs.getStringSet("seen", emptySet()).orEmpty()
                if (vault.load()?.id != s.id) return@launch
                withContext(Dispatchers.Main) {
                    val nm = getSystemService(NotificationManager::class.java)
                    if (!nm.areNotificationsEnabled()) return@withContext
                    nm.createNotificationChannel(NotificationChannel("watch", "待办与提醒", NotificationManager.IMPORTANCE_DEFAULT))
                    if (added.isNotEmpty()) {
                        val pending = board.pending.any { it.key in added }
                        val open = Intent(this@Reminders, MainActivity::class.java)
                            .putExtra("inbox", if (pending) "pending" else "recent")
                            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                        val tap = PendingIntent.getActivity(this@Reminders, ID, open,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                        nm.notify(ID, Notification.Builder(this@Reminders, "watch")
                            .setContentTitle("AgentTeams").setSmallIcon(R.drawable.notification)
                            .setContentText(if (pending) "有新的审批或提问" else "有新的任务动态或提醒")
                            .setLocalOnly(true).setVisibility(Notification.VISIBILITY_PRIVATE)
                            .setContentIntent(tap).setAutoCancel(true).build())
                    }
                    prefs.edit().putStringSet("seen", current).apply()
                }
            } catch (_: CancellationException) {
                return@launch
            } catch (_: Exception) {
                // Retry on the next scheduled interval without clearing the previous snapshot.
            } finally {
                if (isActive) jobFinished(params, false)
            }
        }
        return true
    }
    override fun onStopJob(params: JobParameters): Boolean { job?.cancel(); return false }
}
