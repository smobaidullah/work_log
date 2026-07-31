import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../widgets/custom_button.dart';
import '../../utils/time_format.dart';

class AddWorkPage extends StatefulWidget {
  const AddWorkPage({super.key});

  @override
  State<AddWorkPage> createState() => _AddWorkPageState();
}

class _AddWorkPageState extends State<AddWorkPage> {
  // Form State
  late DateTime _selectedDate;

  // Selection Logic
  String? _selectedSiteId;
  String? _selectedSiteName;
  bool _isCustomSite = false;

  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _customSiteController = TextEditingController();

  // Actual Times
  TimeOfDay? _startTime;
  TimeOfDay? _endTime;

  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    // FIX: Initialize date to Midnight (Strip time)
    DateTime now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
  }

  // ---------------------------------------------------------------------------
  // 1. HELPERS & PARSING
  // ---------------------------------------------------------------------------

  Future<void> _pickDate() async {
    DateTime now = DateTime.now();
    DateTime firstDateOfMonth = DateTime(now.year, now.month, 1);

    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: firstDateOfMonth, // <--- Locks to start of this month
      lastDate: now, // <--- Locks to Today (No future)
    );
    if (picked != null) setState(() => _selectedDate = picked);
  }

  Future<void> _pickTime(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (picked != null) {
      setState(() {
        isStart ? _startTime = picked : _endTime = picked;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // 2. SITE SELECTION LOGIC
  // ---------------------------------------------------------------------------
  void _onSiteSelected(String siteId, List<QueryDocumentSnapshot> allSites) {
    setState(() {
      _selectedSiteId = siteId;

      if (siteId == 'custom_option') {
        _isCustomSite = true;
        _selectedSiteName = null;
        _startTime = null;
        _endTime = null;
      } else {
        _isCustomSite = false;
        try {
          final doc = allSites.firstWhere((d) => d.id == siteId);
          final data = doc.data() as Map<String, dynamic>;

          _selectedSiteName = data['name'];
          _startTime = parseTimeString(data['startTime']);
          _endTime = parseTimeString(data['endTime']);
        } catch (e) {
          debugPrint("Error finding site: $e");
        }
      }
    });
  }

  // ---------------------------------------------------------------------------
  // 3. SAVE LOGIC
  // ---------------------------------------------------------------------------
  void _saveLog() async {
    String? finalSiteName;
    if (_isCustomSite) {
      finalSiteName = _customSiteController.text.trim();
      if (finalSiteName.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Please enter the Custom Site Name")),
        );
        return;
      }
    } else {
      finalSiteName = _selectedSiteName;
    }

    if (finalSiteName == null || _startTime == null || _endTime == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Please select a site and actual times")),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final workerName = prefs.getString('currentUserName') ?? 'Unknown';
      final workerId = prefs.getString('currentUserDocId') ?? 'unknown_id';

      // Check for Split Shift
      // 12:00 AM is technically minute 0. So if End (0) < Start (1200), it crosses midnight.
      bool crossesMidnight =
          timeOfDayToMinutes(_endTime!) < timeOfDayToMinutes(_startTime!);
      String message = "Log Saved!";

      if (crossesMidnight) {
        // Part 1: Start -> Midnight (Always Save)
        await _writeToFirestore(
          date: _selectedDate,
          start: _startTime!,
          end: const TimeOfDay(hour: 0, minute: 0),
          isMidnightSplitStart: true,
          workerName: workerName,
          workerId: workerId,
          siteName: finalSiteName,
        );

        // Part 2: Midnight -> End
        // If it ends exactly at 12:00 AM (0 minutes), we SKIP this part.
        if (timeOfDayToMinutes(_endTime!) > 0) {
          await _writeToFirestore(
            date: _selectedDate.add(const Duration(days: 1)),
            start: const TimeOfDay(hour: 0, minute: 0),
            end: _endTime!,
            isMidnightSplitEnd: true,
            workerName: workerName,
            workerId: workerId,
            siteName: finalSiteName,
          );
          message = "Shift split into 2 days & saved!";
        } else {
          message = "Log Saved (Ends exactly at Midnight)!";
        }
      } else {
        // Normal Shift
        await _writeToFirestore(
          date: _selectedDate,
          start: _startTime!,
          end: _endTime!,
          workerName: workerName,
          workerId: workerId,
          siteName: finalSiteName,
        );
      }

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error saving: $e"),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _writeToFirestore({
    required DateTime date,
    required TimeOfDay start,
    required TimeOfDay end,
    required String workerName,
    required String workerId,
    required String siteName,
    bool isMidnightSplitStart = false,
    bool isMidnightSplitEnd = false,
  }) async {
    int durationMins = 0;
    if (isMidnightSplitStart) {
      durationMins = (24 * 60) - timeOfDayToMinutes(start);
    } else if (isMidnightSplitEnd) {
      durationMins = timeOfDayToMinutes(end);
    } else {
      durationMins = calculateDurationMinutes(start, end);
    }

    String startStr = start.format(context);
    String endStr = isMidnightSplitStart ? "12:00 AM" : end.format(context);
    if (isMidnightSplitEnd) startStr = "12:00 AM";

    await FirebaseFirestore.instance.collection('work_logs').add({
      'workerId': workerId,
      'workerName': workerName,
      'isApproved': false,
      'siteId': _isCustomSite ? 'custom' : _selectedSiteId,
      'workType': siteName,
      'date': DateFormat('d/M/yyyy').format(date),
      'dateObject': Timestamp.fromDate(date),
      'startTime': startStr,
      'endTime': endStr,
      'minutes': durationMins,
      'durationReadable': formatDurationMinutes(durationMins),
      'notes': _notesController.text.trim(),
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Add Work Log")),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. DATE PICKER
                  InkWell(
                    onTap: _pickDate,
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "Date: ${DateFormat('EEE, MMM d, yyyy').format(_selectedDate)}",
                            style: const TextStyle(fontSize: 16),
                          ),
                          const Icon(
                            Icons.calendar_today,
                            color: Colors.indigo,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 15),

                  // 2. SITE SELECTOR (Custom Option Moved to TOP)
                  StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('sites')
                        .orderBy('name')
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (!snapshot.hasData) {
                        return const LinearProgressIndicator();
                      }

                      final allSites = snapshot.data!.docs;
                      List<DropdownMenuItem<String>> dropdownItems = [];

                      // 1. Add "Other / Custom" Option FIRST
                      dropdownItems.add(
                        const DropdownMenuItem(
                          value: "custom_option",
                          child: Text(
                            "➕ Other / Custom Site",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.indigo,
                            ),
                          ),
                        ),
                      );

                      // 2. Add real sites from DB
                      for (var doc in allSites) {
                        final data = doc.data() as Map<String, dynamic>;
                        dropdownItems.add(
                          DropdownMenuItem(
                            value: doc.id,
                            child: Text(data['name'] ?? 'Unknown'),
                          ),
                        );
                      }

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DropdownButtonFormField<String>(
                            decoration: const InputDecoration(
                              labelText: "Select Site",
                              border: OutlineInputBorder(),
                              prefixIcon: Icon(Icons.business),
                            ),
                            initialValue: _selectedSiteId,
                            items: dropdownItems,
                            onChanged: (val) {
                              if (val != null) _onSiteSelected(val, allSites);
                            },
                          ),

                          if (_isCustomSite)
                            Padding(
                              padding: const EdgeInsets.only(top: 15),
                              child: TextField(
                                controller: _customSiteController,
                                decoration: const InputDecoration(
                                  labelText: "Enter Custom Site Name",
                                  border: OutlineInputBorder(),
                                  prefixIcon: Icon(Icons.edit_location_alt),
                                  filled: true,
                                  fillColor: Color(0xFFE8EAF6),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 20),

                  // 3. TIME SECTION
                  _TimeSection(
                    title: "Actual Hours",
                    start: _startTime,
                    end: _endTime,
                    onStart: () => _pickTime(true),
                    onEnd: () => _pickTime(false),
                    color: Colors.blue,
                  ),
                  const SizedBox(height: 20),

                  // 5. NOTES
                  TextField(
                    controller: _notesController,
                    decoration: const InputDecoration(
                      labelText: "Notes (Optional)",
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.note),
                    ),
                    maxLines: 2,
                  ),
                  const SizedBox(height: 30),

                  // 6. SAVE BUTTON
                  CustomButton(
                    text: "Save Log",
                    icon: Icons.save,
                    isLoading: _isLoading,
                    onPressed: _saveLog,
                  ),
                ],
              ),
            ),
    );
  }
}

class _TimeSection extends StatelessWidget {
  final String title;
  final TimeOfDay? start;
  final TimeOfDay? end;
  final VoidCallback onStart;
  final VoidCallback onEnd;
  final MaterialColor color;

  const _TimeSection({
    required this.title,
    required this.start,
    required this.end,
    required this.onStart,
    required this.onEnd,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 16,
            color: color,
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: onStart,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  foregroundColor: color,
                ),
                child: Text(
                  start?.format(context) ?? "Start Time",
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                onPressed: onEnd,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  foregroundColor: color,
                ),
                child: Text(
                  end?.format(context) ?? "End Time",
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
