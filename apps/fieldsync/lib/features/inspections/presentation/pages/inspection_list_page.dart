import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../domain/entities/inspection.dart';
import '../bloc/inspection_bloc.dart';
import '../bloc/inspection_event.dart';
import '../bloc/inspection_state.dart';
import '../widgets/sync_status_banner.dart';
import 'inspection_form_page.dart';

/// Displays cached inspections with optimistic sync badges and live telemetry.
class InspectionListPage extends StatelessWidget {
  const InspectionListPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('FieldSync Inspections')),
      body: BlocConsumer<InspectionBloc, InspectionState>(
        listenWhen: (previous, current) =>
            current.errorMessage != null &&
            current.errorMessage != previous.errorMessage,
        listener: (context, state) {
          final message = state.errorMessage;
          if (message != null) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(message)));
          }
        },
        builder: (context, state) {
          final bloc = context.read<InspectionBloc>();
          return Column(
            children: <Widget>[
              SyncStatusBanner(
                syncStatus: state.syncStatus,
                telemetry: state.telemetry,
                wifiOnlySync: state.wifiOnlySync,
                deadLetters: state.deadLetters,
                onSyncNow: () => bloc.add(const SyncRequested()),
                onWifiOnlyChanged: (enabled) =>
                    bloc.add(WifiOnlySyncToggled(enabled)),
                onRetryDeadLetter: (mutationId) =>
                    bloc.add(DeadLetterRetried(mutationId)),
              ),
              Expanded(child: _buildBody(context, state, bloc)),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(context),
        icon: const Icon(Icons.add),
        label: const Text('New Inspection'),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    InspectionState state,
    InspectionBloc bloc,
  ) {
    if (state.viewStatus == InspectionViewStatus.loading &&
        state.inspections.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.inspections.isEmpty) {
      return const Center(
        child: Text('No inspections recorded yet. Tap + to create one.'),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 88),
      itemCount: state.inspections.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final inspection = state.inspections[index];
        return _InspectionCard(
          inspection: inspection,
          onTap: () => _openForm(context, inspection: inspection),
          onDelete: () => bloc.add(InspectionDeleted(inspection.id)),
        );
      },
    );
  }

  void _openForm(BuildContext context, {Inspection? inspection}) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      final location = inspection == null
          ? '/inspections/new'
          : '/inspections/${inspection.id}';
      unawaited(router.push(location, extra: inspection));
      return;
    }

    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BlocProvider<InspectionBloc>.value(
            value: context.read<InspectionBloc>(),
            child: InspectionFormPage(initialInspection: inspection),
          ),
        ),
      ),
    );
  }
}

class _InspectionCard extends StatelessWidget {
  const _InspectionCard({
    required this.inspection,
    required this.onTap,
    required this.onDelete,
  });

  final Inspection inspection;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: ListTile(
        onTap: onTap,
        title: Text(inspection.title, style: theme.textTheme.titleMedium),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SizedBox(height: 4),
            Text(
              'Site: ${inspection.siteCode} · '
              '${inspection.status.dbValue.toUpperCase()} · '
              'v${inspection.version}',
            ),
            if (inspection.notes.isNotEmpty) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                inspection.notes,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 6),
            _SyncStateBadge(syncState: inspection.syncState),
          ],
        ),
        trailing: IconButton(
          tooltip: 'Delete inspection',
          onPressed: onDelete,
          icon: const Icon(Icons.delete_outline),
        ),
      ),
    );
  }
}

class _SyncStateBadge extends StatelessWidget {
  const _SyncStateBadge({required this.syncState});

  final InspectionSyncState syncState;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (label, color) = switch (syncState) {
      InspectionSyncState.synced => ('Synced', Colors.green),
      InspectionSyncState.pendingSync => ('Pending Sync', colorScheme.primary),
      InspectionSyncState.conflict => ('Conflict', Colors.orange),
      InspectionSyncState.deadLetter => ('Dead Letter', colorScheme.error),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
