import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class ManageStaffPage extends StatefulWidget {
  const ManageStaffPage({super.key});

  @override
  State<ManageStaffPage> createState() => _ManageStaffPageState();
}

class _ManageStaffPageState extends State<ManageStaffPage> {
  final _formKey = GlobalKey<FormState>();

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  String _selectedRole = 'Employee';
  bool _isSaving = false;

  // Creating a Firebase Auth user via the primary FirebaseAuth instance would
  // sign the current admin out and sign in as the new user. A short-lived
  // secondary app avoids that, since there's no backend (Cloud Functions) here.
  Future<UserCredential> _createAuthUserWithoutSigningOutAdmin(
    String email,
    String password,
  ) async {
    final secondaryApp = await Firebase.initializeApp(
      name: 'staffCreation_${DateTime.now().millisecondsSinceEpoch}',
      options: Firebase.app().options,
    );
    try {
      final secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);
      final cred = await secondaryAuth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      await secondaryAuth.signOut();
      return cred;
    } finally {
      await secondaryApp.delete();
    }
  }

  void _showStaffDialog({DocumentSnapshot? doc}) {
    bool isEditing = doc != null;

    if (isEditing) {
      final data = doc.data() as Map<String, dynamic>;
      _nameController.text = data['name'] ?? '';
      _emailController.text = data['email'] ?? '';
      _passwordController.clear();
      _selectedRole = data['role'] ?? 'Employee';
    } else {
      _nameController.clear();
      _emailController.clear();
      _passwordController.clear();
      _selectedRole = 'Employee';
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(isEditing ? "Edit Staff" : "Add New Staff"),
            content: SingleChildScrollView(
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: "Full Name",
                        prefixIcon: Icon(Icons.person),
                      ),
                      validator: (v) => v!.isEmpty ? "Name required" : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _emailController,
                      enabled: !isEditing, // Auth email can't be changed here
                      decoration: const InputDecoration(
                        labelText: "Email (Login ID)",
                        prefixIcon: Icon(Icons.email),
                      ),
                      validator: (v) => v!.isEmpty ? "Email required" : null,
                    ),
                    const SizedBox(height: 10),
                    if (!isEditing)
                      TextFormField(
                        controller: _passwordController,
                        decoration: const InputDecoration(
                          labelText: "Initial Password",
                          prefixIcon: Icon(Icons.key),
                        ),
                        validator: (v) =>
                            v!.length < 6 ? "Min 6 chars" : null,
                      )
                    else
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          icon: const Icon(Icons.mail_lock),
                          label: const Text("Send Password Reset Email"),
                          onPressed: () async {
                            await FirebaseAuth.instance.sendPasswordResetEmail(
                              email: _emailController.text.trim(),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text("Password reset email sent"),
                              ),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 10),

                    DropdownButtonFormField<String>(
                      initialValue: _selectedRole,
                      decoration: const InputDecoration(
                        labelText: "Role",
                        prefixIcon: Icon(Icons.badge),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: "Employee",
                          child: Text("Employee"),
                        ),
                        DropdownMenuItem(value: "Admin", child: Text("Admin")),
                      ],
                      onChanged: (val) => setState(() => _selectedRole = val!),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: _isSaving
                    ? null
                    : () async {
                        if (!_formKey.currentState!.validate()) return;

                        setState(() => _isSaving = true);
                        try {
                          if (isEditing) {
                            await FirebaseFirestore.instance
                                .collection('users')
                                .doc(doc.id)
                                .update({
                                  'name': _nameController.text.trim(),
                                  'role': _selectedRole,
                                });
                          } else {
                            final cred =
                                await _createAuthUserWithoutSigningOutAdmin(
                                  _emailController.text.trim(),
                                  _passwordController.text.trim(),
                                );
                            await FirebaseFirestore.instance
                                .collection('users')
                                .doc(cred.user!.uid)
                                .set({
                                  'name': _nameController.text.trim(),
                                  'email': _emailController.text.trim(),
                                  'role': _selectedRole,
                                  'createdAt': FieldValue.serverTimestamp(),
                                });
                          }

                          if (!context.mounted) return;
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text("Staff Saved!")),
                          );
                        } on FirebaseAuthException catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(e.message ?? "Could not create account"),
                              backgroundColor: Colors.red,
                            ),
                          );
                        } finally {
                          setState(() => _isSaving = false);
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.indigo,
                  foregroundColor: Colors.white,
                ),
                child: Text(isEditing ? "Update" : "Create"),
              ),
            ],
          );
        },
      ),
    );
  }

  // Deletes the Firestore role record, which revokes app access (the login
  // flow requires a users/{uid} doc). The Firebase Auth account itself can
  // only be fully deleted via the Firebase Console or an Admin SDK backend,
  // neither of which this client-only app has.
  void _deleteStaff(String docId, String name) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Confirm Delete"),
        content: Text(
          "Are you sure you want to remove $name? They will no longer be able to log in.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () async {
              await FirebaseFirestore.instance
                  .collection('users')
                  .doc(docId)
                  .delete();
              if (!mounted) return;
              Navigator.pop(context);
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
      appBar: AppBar(
        title: const Text("Manage Staff"),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .orderBy('name')
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return const Center(
              child: Text("No staff found. Tap + to add one."),
            );
          }

          final users = snapshot.data!.docs;

          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: users.length,
            separatorBuilder: (ctx, i) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final doc = users[index];
              final data = doc.data() as Map<String, dynamic>;
              final isAdmin = data['role'] == 'Admin';

              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: isAdmin
                      ? Colors.red.shade100
                      : Colors.indigo.shade100,
                  child: Icon(
                    isAdmin ? Icons.admin_panel_settings : Icons.person,
                    color: isAdmin ? Colors.red : Colors.indigo,
                  ),
                ),
                title: Text(
                  data['name'] ?? 'Unknown',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(data['role'] ?? ''),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit, color: Colors.grey),
                      onPressed: () => _showStaffDialog(doc: doc),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete, color: Colors.red),
                      onPressed: () => _deleteStaff(doc.id, data['name']),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
        onPressed: () => _showStaffDialog(),
        child: const Icon(Icons.add),
      ),
    );
  }
}
