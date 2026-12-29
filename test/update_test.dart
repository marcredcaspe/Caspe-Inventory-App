import 'package:caspe_inventory/core/update_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final hash = 'a' * 64;

  test('a good update file is read', () {
    final u = UpdateInfo.parse('{"code":3,"name":"1.1.1","notes":" Faster reports ","sha256":"$hash","size":1000}')!;
    expect((u.code, u.name, u.notes), (3, '1.1.1', 'Faster reports'));
    expect(u.apkUrl, endsWith('/releases/download/v1.1.1/caspe-inventory.apk'));
  });

  test('anything odd is ignored, never installed', () {
    expect(UpdateInfo.parse('<html>not found</html>'), isNull);
    expect(UpdateInfo.parse('{"code":"3","name":"1.1.1","sha256":"$hash","size":1000}'), isNull);
    expect(UpdateInfo.parse('{"code":3,"name":"../evil","sha256":"$hash","size":1000}'), isNull);
    expect(UpdateInfo.parse('{"code":3,"name":"1.1.1","sha256":"short","size":1000}'), isNull);
  });
}
