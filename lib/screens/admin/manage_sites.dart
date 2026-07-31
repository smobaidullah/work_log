import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../utils/time_format.dart';

class ManageSitesPage extends StatefulWidget {
  const ManageSitesPage({super.key});

  @override
  State<ManageSitesPage> createState() => _ManageSitesPageState();
}

class _ManageSitesPageState extends State<ManageSitesPage> {
  final TextEditingController _nameController = TextEditingController();

  // Actual Default Times
  TimeOfDay? _startTime;
  TimeOfDay? _endTime;

  bool _isLoading = false;

  // ---------------------------------------------------------------------------
  // HELPERS
  // ---------------------------------------------------------------------------
  void _pickTime(bool isStart, StateSetter setStateDialog) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (picked != null) {
      setStateDialog(() {
        isStart ? _startTime = picked : _endTime = picked;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // ADD / EDIT DIALOG
  // ---------------------------------------------------------------------------
  void _showSiteDialog({DocumentSnapshot? doc}) {
    // 1. Reset or Pre-fill Data (Same as before)
    if (doc != null) {
      final data = doc.data() as Map<String, dynamic>;
      _nameController.text = data['name'] ?? '';
      _startTime = parseTimeString(data['startTime']);
      _endTime = parseTimeString(data['endTime']);
    } else {
      _nameController.clear();
      _startTime = null;
      _endTime = null;
    }

    showDialog(
      context: context,
      // 👇 RENAME 'context' to 'dialogCtx'
      builder: (dialogCtx) => StatefulBuilder(
        // 👇 RENAME 'context' to 'builderCtx'
        builder: (builderCtx, setStateDialog) {
          return AlertDialog(
            title: Text(doc == null ? "Add New Activity" : "Edit Activity"),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: "Activity Name",
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Actual Times Section
                  const Text(
                    "Default Actual Hours",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.blue,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _pickTime(true, setStateDialog),
                          child: Text(_startTime?.format(context) ?? "Start"),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _pickTime(false, setStateDialog),
                          child: Text(_endTime?.format(context) ?? "End"),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              // 👇 Use dialogCtx here to close the dialog
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text("Cancel"),
              ),

              ElevatedButton(
                onPressed: () async {
                  if (_nameController.text.trim().isEmpty) return;

                  Navigator.pop(dialogCtx); // Close dialog using dialogCtx
                  setState(() => _isLoading = true);

                  try {
                    Map<String, dynamic> siteData = {
                      'name': _nameController.text.trim(),
                      'startTime': _startTime?.format(context) ?? '',
                      'endTime': _endTime?.format(context) ?? '',
                    };

                    if (doc == null) {
                      await FirebaseFirestore.instance
                          .collection('sites')
                          .add(siteData);
                    } else {
                      await doc.reference.update(siteData);
                    }
                  } catch (e) {
                    // 👇 FIX: Now 'context' refers to the Page, matching 'mounted'
                    if (mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text("Error: $e")));
                    }
                  } finally {
                    if (mounted) setState(() => _isLoading = false);
                  }
                },
                child: Text(doc == null ? "Add" : "Save"),
              ),
            ],
          );
        },
      ),
    );
  }

  void _deleteSite(String docId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Activity?"),
        content: const Text("This cannot be undone."),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () {
              FirebaseFirestore.instance
                  .collection('sites')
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Manage Activities")),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('sites')
                  .orderBy('name')
                  .snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const Center(child: Text("No activities added yet."));
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: docs.length,
                  separatorBuilder: (ctx, i) => const Divider(),
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final data = doc.data() as Map<String, dynamic>;

                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: Colors.indigo.shade100,
                        child: const Icon(Icons.business, color: Colors.indigo),
                      ),
                      title: Text(
                        data['name'] ?? 'Unnamed',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. ACT TIME
                          if (data['startTime'] != null &&
                              data['startTime'].toString().isNotEmpty)
                            Text.rich(
                              TextSpan(
                                children: [
                                  const TextSpan(
                                    text: "Act: ",
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.indigo,
                                    ),
                                  ),
                                  TextSpan(
                                    text:
                                        "${data['startTime']} - ${data['endTime']}",
                                    style: TextStyle(
                                      color: Colors.grey.shade800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit, color: Colors.blue),
                            onPressed: () => _showSiteDialog(doc: doc),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete, color: Colors.red),
                            onPressed: () => _deleteSite(doc.id),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showSiteDialog(),
        child: const Icon(Icons.add),
      ),
    );
  }
}
