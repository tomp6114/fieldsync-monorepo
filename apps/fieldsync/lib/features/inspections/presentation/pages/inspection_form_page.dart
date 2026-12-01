import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../../domain/entities/inspection.dart';
import '../bloc/inspection_bloc.dart';
import '../bloc/inspection_event.dart';

/// Create/edit form dispatching optimistic [InspectionSaved] mutations.
class InspectionFormPage extends StatefulWidget {
  const InspectionFormPage({this.initialInspection, super.key});

  final Inspection? initialInspection;

  @override
  State<InspectionFormPage> createState() => _InspectionFormPageState();
}

class _InspectionFormPageState extends State<InspectionFormPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _siteCodeController;
  late final TextEditingController _notesController;
  late InspectionStatus _status;

  @override
  void initState() {
    super.initState();
    final existing = widget.initialInspection;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _siteCodeController = TextEditingController(text: existing?.siteCode ?? '');
    _notesController = TextEditingController(text: existing?.notes ?? '');
    _status = existing?.status ?? InspectionStatus.draft;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _siteCodeController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.initialInspection != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Edit Inspection' : 'New Inspection'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            TextFormField(
              key: const Key('inspection_title_field'),
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Title is required';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('inspection_site_field'),
              controller: _siteCodeController,
              decoration: const InputDecoration(
                labelText: 'Site Code',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Site code is required';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('inspection_notes_field'),
              controller: _notesController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notes',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            SegmentedButton<InspectionStatus>(
              segments: const <ButtonSegment<InspectionStatus>>[
                ButtonSegment<InspectionStatus>(
                  value: InspectionStatus.draft,
                  label: Text('Draft'),
                ),
                ButtonSegment<InspectionStatus>(
                  value: InspectionStatus.completed,
                  label: Text('Completed'),
                ),
              ],
              selected: <InspectionStatus>{_status},
              onSelectionChanged: (selection) {
                setState(() {
                  _status = selection.first;
                });
              },
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _submit,
              icon: const Icon(Icons.save),
              label: const Text('Save Inspection'),
            ),
          ],
        ),
      ),
    );
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final existing = widget.initialInspection;
    final inspection = Inspection(
      id: existing?.id ?? const Uuid().v4(),
      title: _titleController.text.trim(),
      siteCode: _siteCodeController.text.trim(),
      notes: _notesController.text.trim(),
      status: _status,
      syncState: InspectionSyncState.pendingSync,
      version: existing?.version ?? 1,
      updatedAt: DateTime.now().toUtc(),
    );

    context.read<InspectionBloc>().add(InspectionSaved(inspection));

    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }
}
