import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../utils/time_format.dart';

class AdminHomePage extends StatefulWidget {
  final String? filterName; // If null, shows ALL workers (Master Log)

  const AdminHomePage({super.key, this.filterName});

  @override
  State<AdminHomePage> createState() => _AdminHomePageState();
}

class _AdminHomePageState extends State<AdminHomePage> {
  DateTime _selectedMonth = DateTime.now();
  // ---------------------------------------------------------------------------
  // HELPER: GET DATE STRING
  // ---------------------------------------------------------------------------
  String _formatDate(Map<String, dynamic> data) {
    return data['date'] ?? '';
  }

  // ---------------------------------------------------------------------------
  // EXCEL EXPORT (Updated with Standard Time Format)
  // ---------------------------------------------------------------------------
  Future<void> _exportToExcel(List<QueryDocumentSnapshot> docs) async {
    var excel = Excel.createExcel();
    Sheet sheetObject = excel['Sheet1'];

    // 1. Create Header Row
    sheetObject.appendRow([
      TextCellValue('Date'),
      TextCellValue('Worker'),
      TextCellValue('Activity'),
      TextCellValue('Act. Start'),
      TextCellValue('Act. End'),
      TextCellValue('Notes'),
    ]);

    // 2. Loop through Sorted Data
    for (var doc in docs) {
      final data = doc.data() as Map<String, dynamic>;

      // Format Times using our helper
      String actStart = formatTimeString(data['startTime']);
      String actEnd = formatTimeString(data['endTime']);

      // Add Row to Excel
      sheetObject.appendRow([
        TextCellValue(_formatDate(data)), // Uses your existing date helper
        TextCellValue(data['workerName'] ?? ''),
        TextCellValue(data['siteName'] ?? data['workType'] ?? ''),
        TextCellValue(actStart),
        TextCellValue(actEnd),
        TextCellValue(data['notes'] ?? ''),
      ]);
    }

    // 3. Save and Share
    final directory = await getApplicationDocumentsDirectory();
    // Using current month name in filename for better organization
    String monthName = DateFormat('MMM_yyyy').format(_selectedMonth);
    String filename = "Master_Log_$monthName.xlsx";

    final String path = "${directory.path}/$filename";
    final File file = File(path);
    final List<int>? fileBytes = excel.save();

    if (fileBytes != null) {
      await file.writeAsBytes(fileBytes);
      await Share.shareXFiles([XFile(path)], text: 'Master Log Export');
    }
  }

  void _pickMonth() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedMonth,
      firstDate: DateTime(2023),
      // 👇 THIS IS THE CHANGE: Limits selection to Today
      lastDate: DateTime.now(),
      helpText: 'Select Month',
    );
    if (picked != null) setState(() => _selectedMonth = picked);
  }

  @override
  Widget build(BuildContext context) {
    // Define Month Range (First day to Last day)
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

    // Build Query
    Query query = FirebaseFirestore.instance
        .collection('work_logs')
        .where('dateObject', isGreaterThanOrEqualTo: startOfMonth)
        .where('dateObject', isLessThanOrEqualTo: endOfMonth);

    if (widget.filterName != null) {
      query = query.where('workerName', isEqualTo: widget.filterName);
    }

    query = query.orderBy('dateObject', descending: false);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.filterName == null
                  ? "Master Log"
                  : "${widget.filterName}'s Log",
              style: const TextStyle(fontSize: 18),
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
        ],
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: query.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return Center(
              child: Text(
                "No logs found in ${DateFormat('MMMM').format(_selectedMonth)}.",
              ),
            );
          }

          final docs = snapshot.data!.docs;

          // -------------------------------------------------------------------
          // 1. SORTING LOGIC (Date -> Name -> Time)
          // -------------------------------------------------------------------
          docs.sort((a, b) {
            final dA = a.data() as Map<String, dynamic>;
            final dB = b.data() as Map<String, dynamic>;

            Timestamp tA = dA['dateObject'] ?? Timestamp.now();
            Timestamp tB = dB['dateObject'] ?? Timestamp.now();
            int dateComp = tA.compareTo(tB);
            if (dateComp != 0) return dateComp;

            String nameA = (dA['workerName'] ?? '').toString().toLowerCase();
            String nameB = (dB['workerName'] ?? '').toString().toLowerCase();
            int nameComp = nameA.compareTo(nameB);
            if (nameComp != 0) return nameComp;

            // Helper to parse minutes for sorting
            int getMinutes(String? timeStr) {
              if (timeStr == null) return 0;
              try {
                final clean = timeStr.replaceAll('.', ':').toUpperCase();
                final isPm = clean.contains('PM');
                final parts = clean
                    .replaceAll(RegExp(r'[^0-9:]'), '')
                    .split(':');
                int h = int.parse(parts[0]);
                int m = parts.length > 1 ? int.parse(parts[1]) : 0;
                if (isPm && h < 12) h += 12;
                if (!isPm && h == 12) h = 0;
                return h * 60 + m;
              } catch (e) {
                return 0;
              }
            }

            int minA = getMinutes(dA['startTime']);
            int minB = getMinutes(dB['startTime']);
            return minA.compareTo(minB);
          });

          // Quick Totals
          double totalActualMins = 0;
          for (var doc in docs) {
            final d = doc.data() as Map<String, dynamic>;
            totalActualMins += (d['minutes'] as num? ?? 0).toDouble();
          }

          return Column(
            children: [
              // SUMMARY CARD
              Container(
                padding: const EdgeInsets.all(16),
                color: Colors.grey.shade100,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _SummaryItem(
                      label: "Actual",
                      value: "${(totalActualMins / 60).toStringAsFixed(1)}h",
                      color: Colors.indigo,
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
              ),

              // DATA TABLE
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowColor: WidgetStateProperty.all(
                        Colors.grey.shade200,
                      ),
                      columns: [
                        const DataColumn(
                          label: Text(
                            'Date',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (widget.filterName == null)
                          const DataColumn(
                            label: Text(
                              'Worker',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        const DataColumn(
                          label: Text(
                            'Activity',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        const DataColumn(
                          label: Text(
                            'Act. Time',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                      rows: docs.map((doc) {
                        final data = doc.data() as Map<String, dynamic>;

                        // Prepare Times using the renamed function
                        String actStart = formatTimeString(
                          data['startTime'],
                          fallback: "?",
                        );
                        String actEnd = formatTimeString(
                          data['endTime'],
                          fallback: "?",
                        );

                        return DataRow(
                          cells: [
                            DataCell(Text(_formatDate(data))),
                            if (widget.filterName == null)
                              DataCell(Text(data['workerName'] ?? '-')),
                            DataCell(
                              Text(data['siteName'] ?? data['workType'] ?? '-'),
                            ),

                            // FORMATTED ACT TIME
                            DataCell(Text("$actStart - $actEnd")),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SummaryItem extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _SummaryItem({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(color: color, fontWeight: FontWeight.bold),
        ),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
