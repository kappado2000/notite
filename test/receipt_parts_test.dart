import 'package:flutter_test/flutter_test.dart';
import 'package:notite/services/receipt.dart';

ReceiptSplit _split(List<ReceiptItem> items, List<String> persons) {
  final r = Receipt()..items.addAll(items);
  return ReceiptSplit(r, persons: persons);
}

void main() {
  test('o sticlă de 100 lei băută de 3: 33,33 + 33,33 + 33,34, exact', () {
    final s = _split(
      [ReceiptItem(name: 'Vin', qty: 1, unitPrice: 100, parts: 3)],
      ['Ana', 'Dan', 'Ioana'],
    );
    expect(s.receipt.items[0].units, 3);
    s.set('Ana', 0, 1);
    s.set('Dan', 0, 1);
    s.set('Ioana', 0, 1);
    expect(s.personTotal('Ana'), 33.33);
    expect(s.personTotal('Dan'), 33.33);
    expect(s.personTotal('Ioana'), 33.34);
    expect(s.unassignedTotal, 0);
    expect(s.remaining(0), 0);
  });

  test('o parte rămasă nealocată: restul rămâne de împărțit', () {
    final s = _split(
      [ReceiptItem(name: 'Vin', qty: 1, unitPrice: 90, parts: 3)],
      ['Ana', 'Dan'],
    );
    s.set('Ana', 0, 1);
    s.set('Dan', 0, 1);
    expect(s.personTotal('Ana'), 30);
    expect(s.unassignedTotal, 30);
  });

  test('două sticle, fiecare în 2 părți: 4 părți de împărțit', () {
    final s = _split(
      [ReceiptItem(name: 'Vin', qty: 2, unitPrice: 50, parts: 2)],
      ['Ana', 'Dan'],
    );
    expect(s.receipt.items[0].units, 4);
    s.set('Ana', 0, 3);
    s.set('Dan', 0, 1);
    expect(s.personTotal('Ana'), 75);
    expect(s.personTotal('Dan'), 25);
  });

  test('schimbarea împărțirii șterge alegerile vechi', () {
    final s = _split(
      [ReceiptItem(name: 'Vin', qty: 1, unitPrice: 60, parts: 3)],
      ['Ana'],
    );
    s.set('Ana', 0, 2);
    s.clearItem(0);
    expect(s.taken('Ana', 0), 0);
  });

  test('fără împărțire pe părți, calculul rămâne cel de dinainte', () {
    final s = _split(
      [ReceiptItem(name: 'Bere', qty: 2, unitPrice: 15)],
      ['Ana', 'Dan'],
    );
    s.set('Ana', 0, 1);
    s.set('Dan', 0, 1);
    expect(s.personTotal('Ana'), 15);
    expect(s.personTotal('Dan'), 15);
    expect(s.unassignedTotal, 0);
  });

  test('rezumatul arată partea din produs', () {
    final s = _split(
      [ReceiptItem(name: 'Vin', qty: 1, unitPrice: 90, parts: 3)],
      ['Ana'],
    );
    s.set('Ana', 0, 1);
    expect(s.summary(), contains('Vin (1 din 3 părți) — 30,00 lei'));
  });

  test('parts se păstrează în JSON; fără câmp = 1', () {
    final it = ReceiptItem(name: 'Vin', qty: 1, unitPrice: 90, parts: 3);
    expect(ReceiptItem.fromJson(it.toJson()).parts, 3);
    expect(
      ReceiptItem.fromJson({'name': 'x', 'qty': 1, 'unitPrice': 5, 'total': 5})
          .parts,
      1,
    );
  });
}
