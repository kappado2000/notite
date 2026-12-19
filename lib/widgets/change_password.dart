import 'package:flutter/material.dart';

/// Minimul pentru parola nouă a contului.
const minAccountPassword = 8;

/// Parola veche + parola nouă (de două ori); `null` = a renunțat.
Future<({String old, String next})?> askNewPassword(BuildContext context) =>
    showDialog<({String old, String next})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ChangePasswordDialog(),
    );

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _old = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();
  bool _visible = false;
  String? _error;

  @override
  void dispose() {
    _old.dispose();
    _next.dispose();
    _again.dispose();
    super.dispose();
  }

  void _submit() {
    final error = _old.text.isEmpty
        ? 'Scrie parola de acum.'
        : _next.text.length < minAccountPassword
        ? 'Parola nouă: minim $minAccountPassword caractere.'
        : _next.text == _old.text
        ? 'Parola nouă e la fel ca cea veche.'
        : _next.text != _again.text
        ? 'Parolele noi nu sunt la fel.'
        : null;
    if (error != null) {
      setState(() => _error = error);
    } else {
      Navigator.pop(context, (old: _old.text, next: _next.text));
    }
  }

  Widget _field(TextEditingController c, String label) => TextField(
    controller: c,
    obscureText: !_visible,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(
      labelText: label,
      suffixIcon: IconButton(
        icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
        tooltip: _visible ? 'Ascunde parolele' : 'Arată parolele',
        onPressed: () => setState(() => _visible = !_visible),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.password),
    title: const Text('Schimbă parola contului'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Codul de recuperare rămâne același. Pe celelalte dispozitive și '
            'în extensie te conectezi din nou, cu parola nouă.',
          ),
          const SizedBox(height: 8),
          _field(_old, 'Parola de acum'),
          _field(_next, 'Parola nouă'),
          _field(_again, 'Repetă parola nouă'),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Anulează'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Schimbă')),
    ],
  );
}
