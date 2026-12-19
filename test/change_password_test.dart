import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notite/widgets/change_password.dart';

void main() {
  testWidgets('parola nouă se acceptă doar dacă e validă și repetată', (
    tester,
  ) async {
    ({String old, String next})? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await askNewPassword(context),
            child: const Text('deschide'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('deschide'));
    await tester.pumpAndSettle();

    Future<void> submit(String old, String next, String again) async {
      final values = [old, next, again];
      for (var i = 0; i < 3; i++) {
        await tester.enterText(find.byType(TextField).at(i), values[i]);
      }
      await tester.tap(find.text('Schimbă'));
      await tester.pumpAndSettle();
    }

    await submit('veche-123', 'scurta', 'scurta');
    expect(find.textContaining('minim'), findsOneWidget);
    await submit('veche-123', 'parola-noua-1', 'parola-noua-2');
    expect(find.text('Parolele noi nu sunt la fel.'), findsOneWidget);
    await submit('veche-123', 'parola-noua-1', 'parola-noua-1');
    expect(find.byType(AlertDialog), findsNothing);
    expect(result, (old: 'veche-123', next: 'parola-noua-1'));
  });
}
