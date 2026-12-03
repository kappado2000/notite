import 'package:flutter_test/flutter_test.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/screens/secrets/secret_widgets.dart';

SecretItem _l(String title, [String url = '']) => SecretItem(
  id: title,
  type: SecretType.login,
  title: title,
  url: url,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  test('iconițele aplicațiilor proprii', () {
    expect(ownAppIcon(_l('Calorii Fit Admin')), 'assets/own_apps/calorii.png');
    expect(ownAppIcon(_l('Evidență Vehicule')), 'assets/own_apps/vehicule.png');
    expect(ownAppIcon(_l('Notițe')), 'assets/own_apps/notite.png');
    expect(
      ownAppIcon(_l('x', 'https://delta-kappado.web.app')),
      'assets/own_apps/delta.png',
    );
    expect(ownAppIcon(_l('GitHub', 'https://github.com')), isNull);
    expect(ownAppIcon(_l('Cont bancar BT')), isNull);
  });
}
