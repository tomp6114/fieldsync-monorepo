import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'core/di/injection_container.dart';
import 'core/router/app_router.dart';
import 'features/inspections/presentation/bloc/inspection_bloc.dart';
import 'features/inspections/presentation/bloc/inspection_event.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await configureDependencies();
  runApp(const FieldSyncApp());
}

/// Root widget for the FieldSync Offline-First Operations application.
class FieldSyncApp extends StatelessWidget {
  const FieldSyncApp({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider<InspectionBloc>(
      create: (_) => sl<InspectionBloc>()..add(const InspectionsStarted()),
      child: MaterialApp.router(
        title: 'FieldSync',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E)),
        ),
        routerConfig: AppRouter.router,
      ),
    );
  }
}
