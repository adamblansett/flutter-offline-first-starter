import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/app/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: OfflineFirstApp()));
}
