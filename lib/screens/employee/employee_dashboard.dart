import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:excel/excel.dart' hide Border, TextSpan;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../selection_page.dart';
import 'add_work_page.dart';
import 'employee_profile.dart';
import '../../utils/time_format.dart';

class EmployeeDashboardPage extends StatefulWidget {
  const EmployeeDashboardPage({super.key});

  @override
  State<EmployeeDashboardPage> createState() => _EmployeeDashboardPageState();
}

class _EmployeeDashboardPageState extends State<EmployeeDashboardPage> {
  String _workerName = "Loading...";
  String _workerId = "";
  DateTime _selectedMonth = DateTime.now();

  // 👇 NEW: Scroll Controller Variables
  final ScrollController _scrollController = ScrollController();
  final String _scrollKey = 'employee_scroll_pos';
  bool _hasRestoredScroll =
      false; // <--- NEW: Flag to track if we've jumped yet

  @override
  void initState() {
    super.initState();
    _loadUser();

    // 👇 NEW: Listen to scrolling and save position
    _scrollController.addListener(_saveScrollPosition);
  }

  @override
  void dispose() {
    // 👇 NEW: Clean up the controller when leaving the page
    _scrollController.dispose();
    super.dispose();
  }

  // 👇 NEW: Only save the position IF we have already successfully jumped
  Future<void> _saveScrollPosition() async {
    if (_scrollController.hasClients && _hasRestoredScroll) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_scrollKey, _scrollController.offset);
    }
  }

  Future<void> _loadUser() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _workerName = prefs.getString('currentUserName') ?? "Employee";
      _workerId = prefs.getString('currentUserDocId') ?? "";
    });
  }

  // ---------------------------------------------------------------------------
  // SORTING LOGIC
  // ---------------------------------------------------------------------------

  int _parseTimeMinutes(String timeStr) {
    final TimeOfDay? parsed = parseTimeString(timeStr);
    return parsed != null ? timeOfDayToMinutes(parsed) : 9999;
  }

  List<QueryDocumentSnapshot> _sortDocs(List<QueryDocumentSnapshot> docs) {
    docs.sort((a, b) {
      final dataA = a.data() as Map<String, dynamic>;
      final dataB = b.data() as Map<String, dynamic>;

      // 1. Compare Dates (Year/Month/Day ONLY)
      Timestamp tsA = dataA['dateObject'] ?? Timestamp.now();
      Timestamp tsB = dataB['dateObject'] ?? Timestamp.now();

      DateTime dateA = tsA.toDate();
      DateTime dateB = tsB.toDate();

      // Create "Midnight" versions to compare only the day
      DateTime dayA = DateTime(dateA.year, dateA.month, dateA.day);
      DateTime dayB = DateTime(dateB.year, dateB.month, dateB.day);

      int dateComp = dayA.compareTo(dayB);

      if (dateComp != 0) return dateComp; // Different days? Sort by day.

      // 2. Same Day? Compare Start Times (Morning -> Evening)
      int minutesA = _parseTimeMinutes(dataA['startTime'] ?? '');
      int minutesB = _parseTimeMinutes(dataB['startTime'] ?? '');
      return minutesA.compareTo(minutesB);
    });
    return docs;
  }

  // ---------------------------------------------------------------------------
  // EXCEL EXPORT
  // ---------------------------------------------------------------------------
  Future<void> _exportToExcel(List<QueryDocumentSnapshot> docs) async {
    var excel = Excel.createExcel();
    Sheet sheetObject = excel['Sheet1'];

    sheetObject.appendRow([
      TextCellValue('Date'),
      TextCellValue('Activity'),
      TextCellValue('Act. Start'),
      TextCellValue('Act. End'),
      TextCellValue('Act. Duration'),
      TextCellValue('Notes'),
    ]);

    double totalActualMinutes = 0;

    for (var doc in docs) {
      final data = doc.data() as Map<String, dynamic>;
      totalActualMinutes += (data['minutes'] as num? ?? 0).toDouble();

      String dateStr = data['date'] ?? '';
      sheetObject.appendRow([
        TextCellValue(dateStr),
        TextCellValue(data['workType'] ?? ''),
        TextCellValue(data['startTime'] ?? ''),
        TextCellValue(data['endTime'] ?? ''),
        TextCellValue(data['durationReadable'] ?? ''),
        TextCellValue(data['notes'] ?? ''),
      ]);
    }

    String formatMinutes(double totalMins) {
      int hours = totalMins ~/ 60;
      int mins = totalMins.remainder(60).toInt();
      return "${hours}h ${mins}m";
    }

    sheetObject.appendRow([
      TextCellValue('TOTALS'),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(formatMinutes(totalActualMinutes)),
      TextCellValue(''),
    ]);

    final directory = await getApplicationDocumentsDirectory();
    String filename =
        "${_workerName}_Log_${_selectedMonth.month}_${_selectedMonth.year}.xlsx";
    final String path = "${directory.path}/$filename";
    final File file = File(path);
    final List<int>? fileBytes = excel.save();

    if (fileBytes != null) {
      await file.writeAsBytes(fileBytes);
      await Share.shareXFiles([XFile(path)], text: 'My Work Log');
    }
  }

  void _deleteLog(String docId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Log?"),
        content: const Text("Are you sure you want to delete this entry?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () {
              FirebaseFirestore.instance
                  .collection('work_logs')
                  .doc(docId)
                  .delete();
              Navigator.pop(ctx);
            },
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // FULL EDIT DIALOG
  // ---------------------------------------------------------------------------
  void _editLog(String docId, Map<String, dynamic> data) {
    String selectedSiteId = data['siteId'] ?? 'custom';

    DateTime selectedDate =
        (data['dateObject'] as Timestamp?)?.toDate() ?? DateTime.now();

    final TextEditingController customSiteController = TextEditingController(
      text: selectedSiteId == 'custom' ? (data['workType'] ?? '') : '',
    );
    final TextEditingController notesController = TextEditingController(
      text: data['notes'] ?? '',
    );

    TimeOfDay startTime =
        parseTimeString(data['startTime']) ??
        const TimeOfDay(hour: 7, minute: 0);
    TimeOfDay endTime =
        parseTimeString(data['endTime']) ??
        const TimeOfDay(hour: 17, minute: 0);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setStateDialog) {
          Future<void> pickTime(bool isStart) async {
            final initial = isStart ? startTime : endTime;

            final picked = await showTimePicker(
              context: ctx,
              initialTime: initial,
            );
            if (picked != null) {
              setStateDialog(() {
                if (isStart) {
                  startTime = picked;
                } else {
                  endTime = picked;
                }
              });
            }
          }

          return AlertDialog(
            title: const Text("Edit Work Log"),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: selectedDate,
                          firstDate: DateTime(2023),
                          lastDate: DateTime.now(),
                        );
                        if (picked != null) {
                          setStateDialog(() => selectedDate = picked);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey),
                          borderRadius: BorderRadius.circular(8),
                          color: Colors.indigo.shade50,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              "Date: ${DateFormat('EEE, MMM d, yyyy').format(selectedDate)}",
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.indigo,
                              ),
                            ),
                            const Icon(
                              Icons.calendar_today,
                              color: Colors.indigo,
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 15),

                    StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('sites')
                          .orderBy('name')
                          .snapshots(),
                      builder: (context, snapshot) {
                        if (!snapshot.hasData) {
                          return const LinearProgressIndicator();
                        }

                        List<DropdownMenuItem<String>> siteItems = [];

                        siteItems.add(
                          const DropdownMenuItem(
                            value: 'custom',
                            child: Text(
                              "➕ Other / Custom Activity",
                              style: TextStyle(
                                color: Colors.indigo,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        );

                        final siteDocs = snapshot.data!.docs;
                        for (var doc in siteDocs) {
                          final siteData = doc.data() as Map<String, dynamic>;
                          siteItems.add(
                            DropdownMenuItem(
                              value: doc.id,
                              child: Text(siteData['name'] ?? 'Unnamed'),
                            ),
                          );
                        }

                        if (selectedSiteId != 'custom' &&
                            !siteDocs.any((d) => d.id == selectedSiteId)) {
                          selectedSiteId = 'custom';
                        }

                        return Column(
                          children: [
                            DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue: selectedSiteId,
                              decoration: const InputDecoration(
                                labelText: "Select Activity",
                                border: OutlineInputBorder(),
                              ),
                              items: siteItems,
                              onChanged: (val) {
                                setStateDialog(() {
                                  selectedSiteId = val!;
                                });
                              },
                            ),
                            if (selectedSiteId == 'custom')
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: TextField(
                                  controller: customSiteController,
                                  decoration: const InputDecoration(
                                    labelText: "Enter Custom Activity Name",
                                    border: OutlineInputBorder(),
                                    filled: true,
                                    fillColor: Color(0xFFE8EAF6),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 15),

                    const Text(
                      "Actual Hours",
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.indigo,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => pickTime(true),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              side: const BorderSide(
                                color: Colors.indigo,
                                width: 1,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              startTime.format(context),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            "to",
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => pickTime(false),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              side: const BorderSide(
                                color: Colors.indigo,
                                width: 1,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              endTime.format(context),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),

                    TextField(
                      controller: notesController,
                      decoration: const InputDecoration(
                        labelText: "Notes",
                        border: OutlineInputBorder(),
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  final String startStr = startTime.format(context);
                  final String endStr = endTime.format(context);

                  String finalSiteName = '';
                  if (selectedSiteId == 'custom') {
                    finalSiteName = customSiteController.text.trim();
                    if (finalSiteName.isEmpty) return;
                  } else {
                    var siteSnap = await FirebaseFirestore.instance
                        .collection('sites')
                        .doc(selectedSiteId)
                        .get();
                    if (siteSnap.exists) {
                      finalSiteName = siteSnap.data()?['name'] ?? 'Unknown';
                    }
                  }

                  int duration = calculateDurationMinutes(startTime, endTime);

                  await FirebaseFirestore.instance
                      .collection('work_logs')
                      .doc(docId)
                      .update({
                        'date': DateFormat('d/M/yyyy').format(selectedDate),
                        'dateObject': Timestamp.fromDate(selectedDate),
                        'siteId': selectedSiteId,
                        'workType': finalSiteName,
                        'startTime': startStr,
                        'endTime': endStr,
                        'minutes': duration,
                        'durationReadable': formatDurationMinutes(duration),
                        'notes': notesController.text.trim(),
                        // Note: Employees editing do not mark it as edited by admin
                        // Note: If they edit it, we probably want it to go back to unapproved!
                        'isApproved':
                            false, // 👇 NEW: Re-editing sends it back to unapproved!
                      });

                  if (context.mounted) Navigator.pop(dialogCtx);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.indigo,
                  foregroundColor: Colors.white,
                ),
                child: const Text("Update Log"),
              ),
            ],
          );
        },
      ),
    );
  }

  void _pickMonth() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedMonth,
      firstDate: DateTime(2024),
      lastDate: DateTime.now(),
      helpText: 'Select Month',
    );
    if (picked != null) setState(() => _selectedMonth = picked);
  }

  @override
  Widget build(BuildContext context) {
    DateTime startOfMonth = DateTime(
      _selectedMonth.year,
      _selectedMonth.month,
      1,
    );
    DateTime endOfMonth = DateTime(
      _selectedMonth.year,
      _selectedMonth.month + 1,
      0,
      23,
      59,
      59,
    );
    DateTime now = DateTime.now();
    bool isCurrentMonth =
        _selectedMonth.month == now.month && _selectedMonth.year == now.year;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Hi, $_workerName",
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              DateFormat('MMMM yyyy').format(_selectedMonth),
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.calendar_month),
            onPressed: _pickMonth,
          ),
          IconButton(
            icon: const Icon(Icons.person),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => EmployeeProfilePage(docId: _workerId),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await FirebaseAuth.instance.signOut();
              final prefs = await SharedPreferences.getInstance();
              await prefs.remove('currentUserName');
              await prefs.remove('currentUserDocId');
              if (!context.mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (context) => const SelectionPage()),
                (route) => false,
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. TOTALS CARD
          StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance
                .collection('work_logs')
                .where('workerId', isEqualTo: _workerId)
                .where('dateObject', isGreaterThanOrEqualTo: startOfMonth)
                .where('dateObject', isLessThanOrEqualTo: endOfMonth)
                .snapshots(),
            builder: (context, snapshot) {
              int totalActualMins = 0;
              List<QueryDocumentSnapshot> docs = [];

              if (snapshot.hasData) {
                docs = _sortDocs(snapshot.data!.docs);
                for (var doc in docs) {
                  final data = doc.data() as Map<String, dynamic>;
                  totalActualMins += (data['minutes'] as num? ?? 0).toInt();
                }
              }

              return Container(
                width: double.infinity,
                margin: const EdgeInsets.all(16),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.indigo.shade50,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.grey.shade200,
                      blurRadius: 10,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "Total Actual Hours",
                          style: TextStyle(
                            color: Colors.indigo,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          "${(totalActualMins / 60).toStringAsFixed(2)} Hours",
                          style: const TextStyle(
                            color: Colors.indigo,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    if (docs.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.download, color: Colors.green),
                        onPressed: () => _exportToExcel(docs),
                      ),
                  ],
                ),
              );
            },
          ),

          // 2. LIST OF LOGS
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('work_logs')
                  .where('workerId', isEqualTo: _workerId)
                  .where('dateObject', isGreaterThanOrEqualTo: startOfMonth)
                  .where('dateObject', isLessThanOrEqualTo: endOfMonth)
                  .orderBy('dateObject', descending: false)
                  .snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final docs = _sortDocs(snapshot.data!.docs);

                if (docs.isEmpty) {
                  return const Center(child: Text("No logs added this month."));
                }

                // 👇 NEW: Jump to saved position ONLY AFTER data is loaded
                if (!_hasRestoredScroll) {
                  WidgetsBinding.instance.addPostFrameCallback((_) async {
                    final prefs = await SharedPreferences.getInstance();
                    double? savedPos = prefs.getDouble(_scrollKey);

                    // Only jump if there is a saved position
                    if (savedPos != null && _scrollController.hasClients) {
                      // Prevent scrolling past the actual max length of the loaded list
                      if (savedPos >
                          _scrollController.position.maxScrollExtent) {
                        savedPos = _scrollController.position.maxScrollExtent;
                      }
                      _scrollController.jumpTo(savedPos);
                    }
                    _hasRestoredScroll =
                        true; // Mark as done so it can start saving again
                  });
                }

                return ListView.builder(
                  // 👇 NEW: Attached the scroll controller
                  controller: _scrollController,
                  // 👇 NEW: Bottom padding set to 90
                  padding: const EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 16,
                    bottom: 90,
                  ),
                  itemCount: docs.length,
                  itemBuilder: (context, index) {
                    final data = docs[index].data() as Map<String, dynamic>;

                    Timestamp ts = data['dateObject'] ?? Timestamp.now();
                    DateTime dt = ts.toDate();
                    String dayName = DateFormat('EEE').format(dt);
                    String dayNumber = DateFormat('d').format(dt);

                    String site = data['workType'] ?? 'Unknown Activity';
                    String actualTime =
                        "${data['startTime']} - ${data['endTime']}";
                    String duration = data['durationReadable'] ?? "";
                    bool isEdited = data['isEditedByAdmin'] == true;

                    // 👇 NEW: Treat old logs as approved by default
                    bool isApproved = data['isApproved'] ?? true;

                    // 👇 NEW: Wrapped the container in Opacity based on approval
                    return Opacity(
                      opacity: isApproved
                          ? 1.0
                          : 0.5, // 50% faded if unapproved
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.indigo.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    dayName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.indigo,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    dayNumber,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.indigo,
                                      fontSize: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 15),

                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    site,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Text(
                                    "Act: $actualTime",
                                    style: const TextStyle(
                                      color: Colors.indigo,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  Text(
                                    duration,
                                    style: const TextStyle(
                                      color: Colors.indigo,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                  if (isEdited)
                                    const Text(
                                      "Edited by Admin",
                                      style: TextStyle(
                                        color: Colors.red,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  // 👇 NEW: Shows if waiting for approval
                                  if (!isApproved)
                                    const Text(
                                      "Pending Approval",
                                      style: TextStyle(
                                        color: Colors.deepOrange,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),

                            if (isCurrentMonth) ...[
                              IconButton(
                                icon: const Icon(
                                  Icons.edit,
                                  size: 20,
                                  color: Colors.blue,
                                ),
                                onPressed: () => _editLog(docs[index].id, data),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.delete,
                                  size: 20,
                                  color: Colors.red,
                                ),
                                onPressed: () => _deleteLog(docs[index].id),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AddWorkPage()),
          );
        },
        label: const Text("Add Work"),
        icon: const Icon(Icons.add),
        backgroundColor: Colors.indigo,
      ),
    );
  }
}
