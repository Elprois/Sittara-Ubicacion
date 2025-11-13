import 'package:flutter/material.dart';
import 'src/features/auth/presentation/screens/login_screen.dart';
import 'src/features/home/presentation/screens/welcome_screen.dart';
import 'src/features/home/presentation/screens/menu_screen.dart';
import 'src/features/home/presentation/screens/home_screen.dart';
import 'src/features/location/presentation/screens/my_location_screen.dart';


void main() => runApp(const SittaraApp());

class SittaraApp extends StatelessWidget {
  const SittaraApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seedColor = Color(0xFFE85D04);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Sittara',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: seedColor),
        scaffoldBackgroundColor: const Color(0xFFF9F7F5),
        appBarTheme: const AppBarTheme(
          centerTitle: true,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      initialRoute: '/login',
      routes: {
        '/welcome': (context) => const WelcomeScreen(),
        '/login': (context) => const LoginScreen(),
        '/home': (context) => const HomeScreen(),
        '/menu': (context) => const MenuPage(),
        '/my-location': (context) => const MyLocationScreen(),
      },
    );
  }
}