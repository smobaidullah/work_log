import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/selection_page.dart';
import 'screens/admin/admin_dashboard.dart'; // 1. FIX: Import Dashboard, not Directory
import 'screens/employee/employee_dashboard.dart';
import 'utils/update_checker.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Work Log App', // 2. CLEANUP: Updated Title
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: const AuthCheck(),
    );
  }
}

class AuthCheck extends StatefulWidget {
  // Overridable for widget tests, which can't reach a real Firebase project.
  final FirebaseAuth? auth;

  const AuthCheck({super.key, this.auth});

  @override
  State<AuthCheck> createState() => _AuthCheckState();
}

class _AuthCheckState extends State<AuthCheck> {
  FirebaseAuth get _auth => widget.auth ?? FirebaseAuth.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkForUpdate(context);
    });
  }

  // Firebase Auth is the source of truth for "is someone logged in".
  // Role comes from the matching users/{uid} Firestore doc, keyed by Auth UID.
  Future<Widget> _resolveStartScreen(User user) async {
    final doc = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .get();

    if (!doc.exists) {
      // Auth account exists but no matching role doc (e.g. deleted staff) -> deny access.
      await _auth.signOut();
      return const SelectionPage();
    }

    final data = doc.data()!;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('currentUserName', data['name'] ?? '');
    await prefs.setString('currentUserDocId', user.uid);

    final role = data['role'];
    if (role == 'Admin' || role == 'admin') {
      return const AdminDashboardPage();
    }
    return const EmployeeDashboardPage();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _auth.authStateChanges(),
      builder: (context, authSnapshot) {
        if (authSnapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final user = authSnapshot.data;
        if (user == null) {
          return const SelectionPage();
        }

        return FutureBuilder<Widget>(
          future: _resolveStartScreen(user),
          builder: (context, screenSnapshot) {
            if (!screenSnapshot.hasData) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            return screenSnapshot.data!;
          },
        );
      },
    );
  }
}
