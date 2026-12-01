import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../features/inspections/domain/entities/inspection.dart';
import '../../features/inspections/presentation/bloc/inspection_bloc.dart';
import '../../features/inspections/presentation/pages/inspection_form_page.dart';
import '../../features/inspections/presentation/pages/inspection_list_page.dart';

/// Declarative [GoRouter] configuration for FieldSync.
class AppRouter {
  AppRouter._();

  static final GoRouter router = GoRouter(
    initialLocation: '/',
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (BuildContext context, GoRouterState state) {
          return const InspectionListPage();
        },
      ),
      GoRoute(
        path: '/inspections/new',
        builder: (BuildContext context, GoRouterState state) {
          return const InspectionFormPage();
        },
      ),
      GoRoute(
        path: '/inspections/:id',
        builder: (BuildContext context, GoRouterState state) {
          final extra = state.extra;
          var initial = extra is Inspection ? extra : null;
          if (initial == null) {
            final id = state.pathParameters['id'];
            final items = context.read<InspectionBloc>().state.inspections;
            for (final item in items) {
              if (item.id == id) {
                initial = item;
                break;
              }
            }
          }
          return InspectionFormPage(initialInspection: initial);
        },
      ),
    ],
  );
}
