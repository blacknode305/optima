import 'package:flutter_test/flutter_test.dart';
import 'package:optima/app_updates.dart';
import 'package:optima/model.dart';

void main() {
  test('Only newer builds from the Optima repository can be downloaded', () {
    final record = {
      'versionCode': optimaBuild + 1,
      'url': 'https://github.com/blacknode305/optima/releases/download/v1/Optima.apk',
      'sha256': 'a' * 64,
    };
    expect(UpdateRelease.parse(record)?.code, optimaBuild + 1);
    expect(
      UpdateRelease.parse({...record, 'versionCode': optimaBuild}),
      isNull,
    );
    for (final url in [
      'http://github.com/blacknode305/optima/releases/download/v1/Optima.apk',
      'https://github.com/other/optima/releases/download/v1/Optima.apk',
      'https://github.com.example.org/blacknode305/optima/releases/download/v1/Optima.apk',
    ]) {
      expect(
        () => UpdateRelease.parse({...record, 'url': url}),
        throwsFormatException,
      );
    }
    expect(
      () => UpdateRelease.parse({...record, 'sha256': 'short'}),
      throwsFormatException,
    );
  });
  test('Supplier and declaration must refer to the same product variant', () {
    final p = SupplyProduct.fromJson({
      'id': 3,
      'name': 'Минтай',
      'supplierIds': [1, 2],
      'branchIds': [1],
    });
    final docs = [
      SupplyDeclaration.fromJson({
        'id': 4,
        'productIds': [3],
        'supplierId': 2,
        'documentNumber': 'A',
      }),
      SupplyDeclaration.fromJson({
        'id': 5,
        'productIds': [3],
        'supplierId': 1,
        'documentType': 'certificate',
      }),
    ];
    expect(p.matchesDeclarationFilter(docs, 1, 1), isFalse);
    expect(p.matchesDeclarationFilter(docs, 1, 2), isTrue);
    expect(p.matchesDeclarationFilter(docs, 2, 1), isTrue);
    expect(p.matchesDeclarationFilter(docs, 2, 2), isFalse);
    expect(p.matchesDeclarationFilter(docs, 3, 0), isFalse);
  });
}
