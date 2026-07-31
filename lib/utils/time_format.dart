import 'package:flutter/material.dart';

/// Parses time strings like "2:00 PM", "14:00", "8.00am" into a [TimeOfDay].
/// Returns null if the string is empty or cannot be parsed into a valid time.
TimeOfDay? parseTimeString(String? timeStr) {
  if (timeStr == null || timeStr.trim().isEmpty) return null;
  try {
    final String clean = timeStr.replaceAll('.', ':').trim().toUpperCase();
    final bool isPm = clean.contains('PM');
    final bool isAm = clean.contains('AM');

    final String digits = clean.replaceAll(RegExp(r'[^0-9:]'), '');
    final List<String> parts = digits.split(':');
    if (parts.isEmpty || parts[0].isEmpty) return null;

    int hour = int.parse(parts[0]);
    final int minute = parts.length > 1 ? int.parse(parts[1]) : 0;

    if (isPm && hour < 12) hour += 12;
    if (isAm && hour == 12) hour = 0;

    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

    return TimeOfDay(hour: hour, minute: minute);
  } catch (e) {
    return null;
  }
}

/// Reformats a raw time string (any input format [parseTimeString] accepts)
/// into standard "hh:mm a" form. Returns [fallback] if [timeStr] is empty,
/// or [timeStr] unchanged if it's non-empty but couldn't be parsed.
String formatTimeString(String? timeStr, {String fallback = ""}) {
  if (timeStr == null || timeStr.trim().isEmpty) return fallback;

  final TimeOfDay? parsed = parseTimeString(timeStr);
  if (parsed == null) return timeStr;

  final int hourOfPeriod = parsed.hourOfPeriod == 0 ? 12 : parsed.hourOfPeriod;
  final String hStr = hourOfPeriod.toString().padLeft(2, '0');
  final String mStr = parsed.minute.toString().padLeft(2, '0');
  final String aStr = parsed.period == DayPeriod.am ? "AM" : "PM";
  return "$hStr:$mStr $aStr";
}

int timeOfDayToMinutes(TimeOfDay time) => time.hour * 60 + time.minute;

/// Minutes between [start] and [end], wrapping past midnight if [end] is
/// earlier in the day than [start].
int calculateDurationMinutes(TimeOfDay start, TimeOfDay end) {
  final int startMins = timeOfDayToMinutes(start);
  int endMins = timeOfDayToMinutes(end);
  if (endMins < startMins) endMins += 1440;
  return endMins - startMins;
}

String formatDurationMinutes(int totalMinutes) {
  final int hours = totalMinutes ~/ 60;
  final int minutes = totalMinutes % 60;
  return '${hours}h ${minutes}m';
}
