import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/shared_provider.dart';

AccountModel _user(String server) => AccountModel(
  id: 'same-user',
  name: server,
  avatar: '',
  lastUsed: DateTime.utc(2026),
  credentials: CredentialsModel(serverId: server, url: 'https://$server.invalid'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final a = _user('a');
  final b = _user('b');
  late SharedHelper helper;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    helper = SharedHelper(sharedPreferences: await SharedPreferences.getInstance());
  });

  test('simultaneous changes to the same user on two servers both survive', () async {
    await helper.saveAccounts([a, b]);
    await Future.wait([
      helper.updateAccountInfo(a.copyWith(searchQueryHistory: ['a-only'])),
      helper.updateAccountInfo(b.copyWith(includeHiddenViews: true)),
    ]);
    final saved = helper.getAccounts();
    expect(saved.map((u) => u.name), ['a', 'b']);
    expect(saved.first.searchQueryHistory, ['a-only']);
    expect(saved.first.includeHiddenViews, isFalse);
    expect(saved.last.searchQueryHistory, isEmpty);
    expect(saved.last.includeHiddenViews, isTrue);
  });

  test('a settings write cannot undo a later login or restore a removed account', () async {
    await helper.saveAccounts([a]);
    final pending = helper.updateAccountInfo(a.copyWith(name: 'updated'));
    await helper.addAccount(b);
    await pending;
    expect(helper.getAccounts().map((u) => u.name), ['updated', 'b']);

    final edit = helper.updateAccountInfo(b.copyWith(name: 'outdated'));
    await helper.saveAccounts([a]);
    await edit;
    expect(helper.getAccounts().map((u) => u.name), ['a']);
    await helper.updateAccountInfo(b);
    expect(helper.getAccounts().map((u) => u.name), ['a']);
  });

  test('a late update on an empty device does not write an empty account store', () async {
    await helper.updateAccountInfo(a);
    expect(helper.sharedPreferences.getKeys(), isEmpty);
  });

  test('intentional add replaces the matching account and retains the other server', () async {
    await helper.saveAccounts([a, b]);
    await helper.addAccount(a.copyWith(name: 'new'));
    expect(helper.getAccounts().map((u) => u.name), ['new', 'b']);
    expect(helper.getAccounts().last.lastUsed, b.lastUsed);
  });
}
