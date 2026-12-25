package com.fantastodo.app.ui

import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale

/** Date and time labels, matching the website's wording. */
object Format {
    private val monthDay = DateTimeFormatter.ofPattern("MMM d", Locale.getDefault())
    private val monthDayYear = DateTimeFormatter.ofPattern("MMM d, yyyy", Locale.getDefault())
    private val time = DateTimeFormatter.ofPattern("h:mm a", Locale.getDefault())

    /**
     * The account's timezone (from the server), so "today" matches the
     * website and reminders even when the phone is set differently.
     */
    @Volatile
    var zone: ZoneId = ZoneId.systemDefault()

    fun today(): LocalDate = LocalDate.now(zone)

    fun parseDate(text: String?): LocalDate? = text?.let { runCatching { LocalDate.parse(it) }.getOrNull() }

    fun parseTime(text: String?): LocalTime? = text?.let { runCatching { LocalTime.parse(it) }.getOrNull() }

    /** "Today", "Tomorrow", "Friday", "Dec 20", "Jan 3, 2028". */
    fun day(date: LocalDate, today: LocalDate = today()): String {
        val diff = date.toEpochDay() - today.toEpochDay()
        return when {
            diff == 0L -> "Today"
            diff == 1L -> "Tomorrow"
            diff == -1L -> "Yesterday"
            diff in 2..6 -> date.dayOfWeek.getDisplayName(TextStyle.FULL, Locale.getDefault())
            date.year == today.year -> date.format(monthDay)
            else -> date.format(monthDayYear)
        }
    }

    fun time(value: LocalTime): String = value.format(time)

    /** "Tomorrow 3:00 PM", or null without a date. */
    fun due(dueDate: String?, dueTime: String?, today: LocalDate = today()): String? {
        val date = parseDate(dueDate) ?: return null
        val at = parseTime(dueTime)?.let { " " + time(it) } ?: ""
        return day(date, today) + at
    }

    /** "At the due time", "30 minutes before", "1 day before". */
    fun reminderOffset(minutes: Int): String = when {
        minutes == 0 -> "At the due time"
        minutes % 1440 == 0 -> plural(minutes / 1440, "day") + " before"
        minutes % 60 == 0 -> plural(minutes / 60, "hour") + " before"
        else -> plural(minutes, "minute") + " before"
    }

    private fun plural(n: Int, word: String) = if (n == 1) "1 $word" else "$n ${word}s"
}
