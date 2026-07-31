import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:excel/excel.dart' hide Border, TextSpan;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart'; // 👇 Added for Scroll Memory
import '../../utils/time_format.dart';

class AdminWorkerLogsPage extends StatefulWidget {
  final String workerId;
  final String workerName;

  const AdminWorkerLogsPage({
    super.key,
    required this.workerId,
    required this.workerName,
  });

  @override
  State<AdminWorkerLogsPage> createState() => _AdminWorkerLogsPageState();
}

class _AdminWorkerLogsPageState extends State<AdminWorkerLogsPage> {
  DateTime _selectedMonth = DateTime.now();

  // 👇 Scroll Controller Variables
  final ScrollController _scrollController = ScrollController();
  late String _scrollKey;
  bool _hasRestoredScroll =
      false; // <--- NEW: Flag to track if we've jumped yet

  @override
  void initState() {
    super.initState();
    // Use this line for Admin: _scrollKey = 'admin_scroll_pos_${widget.workerId}';
    _scrollKey = 'admin_scroll_pos_${widget.workerId}';

    _scrollController.addListener(_saveScrollPosition);
  }

  @override
  void dispose() {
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
      TextCellValue('Status'),
    ]);

    for (var doc in docs) {
      final data = doc.data() as Map<String, dynamic>;
      sheetObject.appendRow([
        TextCellValue(data['date'] ?? ''),
        TextCellValue(data['workType'] ?? ''),
        TextCellValue(data['startTime'] ?? ''),
        TextCellValue(data['endTime'] ?? ''),
        TextCellValue(data['durationReadable'] ?? ''),
        TextCellValue(data['notes'] ?? ''),
        TextCellValue(data['isEditedByAdmin'] == true ? 'Edited by Admin' : ''),
      ]);
    }

    final directory = await getApplicationDocumentsDirectory();
    String filename = "${widget.workerName}_Log_AdminExport.xlsx";
    final String path = "${directory.path}/$filename";
    final File file = File(path);
    final List<int>? fileBytes = excel.save();

    if (fileBytes != null) {
      await file.writeAsBytes(fileBytes);
      await Share.shareXFiles([XFile(path)], text: 'Admin Export');
    }
  }

  // ---------------------------------------------------------------------------
  // FULL EDIT DIALOG
  // ---------------------------------------------------------------------------
  void _showEditDialog(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;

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
                      .doc(doc.id)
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
                        'isEditedByAdmin': true,
                        'isApproved':
                            true, // 👇 NEW: Auto-approves if Admin fixes it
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

  void _deleteLog(String docId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Log?"),
        content: const Text("This cannot be undone."),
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

  void _pickMonth() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedMonth,
      firstDate: DateTime(2023),
      lastDate: DateTime.now(),
      helpText: 'Select Month',
    );
    if (picked != null) setState(() => _selectedMonth = picked);
  }

  // 👇 NEW: Helper function to approve logs instantly without opening the dialog
  void _approveLog(String docId) {
    FirebaseFirestore.instance.collection('work_logs').doc(docId).update({
      'isApproved': true,
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Shift Approved! ✅"),
        duration: Duration(seconds: 1),
      ),
    );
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

    return Scaffold(
      appBar: AppBar(
        title: Text("${widget.workerName}'s Log"),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.calendar_month),
            onPressed: _pickMonth,
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. STATS HEADER
          StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance
                .collection('work_logs')
                .where('workerId', isEqualTo: widget.workerId)
                .where('dateObject', isGreaterThanOrEqualTo: startOfMonth)
                .where('dateObject', isLessThanOrEqualTo: endOfMonth)
                .snapshots(),
            builder: (context, snapshot) {
              double totalActual = 0;
              List<QueryDocumentSnapshot> docs = [];

              if (snapshot.hasData) {
                docs = snapshot.data!.docs;
                for (var doc in docs) {
                  final data = doc.data() as Map<String, dynamic>;
                  // Only count approved logs towards the total? For now, we'll keep counting all of them.
                  totalActual += (data['minutes'] as num? ?? 0).toDouble();
                }
              }

              return Container(
                padding: const EdgeInsets.all(16),
                color: Colors.grey.shade100,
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
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          "${(totalActual / 60).toStringAsFixed(1)}h",
                          style: const TextStyle(
                            color: Colors.indigo,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    ElevatedButton.icon(
                      onPressed: () => _exportToExcel(docs),
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text("Excel"),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          // 2. LOG LIST
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('work_logs')
                  .where('workerId', isEqualTo: widget.workerId)
                  .where('dateObject', isGreaterThanOrEqualTo: startOfMonth)
                  .where('dateObject', isLessThanOrEqualTo: endOfMonth)
                  .snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                var docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const Center(child: Text("No logs found."));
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

                docs.sort((a, b) {
                  final dA = a.data() as Map<String, dynamic>;
                  final dB = b.data() as Map<String, dynamic>;

                  Timestamp tA = dA['dateObject'] ?? Timestamp.now();
                  Timestamp tB = dB['dateObject'] ?? Timestamp.now();
                  int dateComparison = tA.compareTo(tB);

                  if (dateComparison == 0) {
                    TimeOfDay timeA =
                        parseTimeString(dA['startTime']) ??
                        const TimeOfDay(hour: 0, minute: 0);
                    TimeOfDay timeB =
                        parseTimeString(dB['startTime']) ??
                        const TimeOfDay(hour: 0, minute: 0);
                    int minA = timeOfDayToMinutes(timeA);
                    int minB = timeOfDayToMinutes(timeB);
                    return minA.compareTo(minB);
                  }
                  return dateComparison;
                });

                return ListView.separated(
                  controller:
                      _scrollController, // 👇 NEW: Scroll Memory Attached
                  padding: const EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 16,
                    bottom: 90,
                  ), // 👇 NEW: Bottom padding
                  itemCount: docs.length,
                  separatorBuilder: (ctx, i) => const Divider(),
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final data = doc.data() as Map<String, dynamic>;

                    // 👇 NEW: Check if approved
                    bool isApproved = data['isApproved'] ?? true;

                    return Opacity(
                      opacity: isApproved
                          ? 1.0
                          : 0.6, // 👇 NEW: Fades if not approved
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Date Box
                          Container(
                            width: 60,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: isApproved
                                  ? Colors.indigo.shade50
                                  : Colors.orange.shade50,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  _getDatePart(data['date'] ?? '', 0),
                                  style: TextStyle(
                                    color: isApproved
                                        ? Colors.indigo.shade800
                                        : Colors.deepOrange,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  _getDatePart(data['date'] ?? '', 1),
                                  style: TextStyle(
                                    color: isApproved
                                        ? Colors.indigo.shade800
                                        : Colors.deepOrange,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),

                          // 2. Activity Details
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  data['workType'] ?? 'Unknown Activity',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  "Act: ${data['startTime']} - ${data['endTime']}",
                                  style: TextStyle(
                                    color: Colors.indigo.shade700,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),

                                const SizedBox(height: 4),
                                Text(
                                  data['durationReadable'] ?? '',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.indigo,
                                    fontSize: 13,
                                  ),
                                ),

                                // 👇 NEW: Pending Approval Tag
                                if (!isApproved)
                                  const Text(
                                    "Pending Approval",
                                    style: TextStyle(
                                      color: Colors.deepOrange,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                              ],
                            ),
                          ),

                          // 3. Edit Buttons & Approve Button
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // 👇 NEW: Approve Button (Only shows if NOT approved)
                                  if (!isApproved)
                                    InkWell(
                                      onTap: () => _approveLog(doc.id),
                                      child: const Icon(
                                        Icons.check_circle,
                                        size: 24,
                                        color: Colors.green,
                                      ),
                                    ),
                                  if (!isApproved) const SizedBox(width: 12),

                                  InkWell(
                                    onTap: () => _showEditDialog(doc),
                                    child: const Icon(
                                      Icons.edit,
                                      size: 18,
                                      color: Colors.blue,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  InkWell(
                                    onTap: () => _deleteLog(doc.id),
                                    child: const Icon(
                                      Icons.delete,
                                      size: 18,
                                      color: Colors.red,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _getDatePart(String dateStr, int part) {
    try {
      List<String> parts = dateStr.split('/');
      if (parts.length == 3) {
        DateTime dt = DateTime(
          int.parse(parts[2]),
          int.parse(parts[1]),
          int.parse(parts[0]),
        );
        if (part == 0) {
          const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
          return days[dt.weekday - 1];
        }
        if (part == 1) return parts[0];
      }
    } catch (e) {
      return (part == 0) ? 'Day' : '?';
    }
    return '?';
  }
}
