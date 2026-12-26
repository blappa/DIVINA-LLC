import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/avatar_profil.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

class _SelecteurPhoto extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile.fromData(
    Uint8List.fromList(image.encodePng(image.Image(width: 4, height: 4))),
    name: 'portrait.png',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var role = 'VENDEUR';
  var erreurPhoto = false;
  var bucketAbsent = false;
  Uint8List? photo;
  final cheminsEcrits = <String>[];

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path == '/auth/v1/token') {
          final payload = base64Url
              .encode(
                utf8.encode(
                  jsonEncode({
                    'sub': '00000000-0000-4000-8000-000000000101',
                    'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                  }),
                ),
              )
              .replaceAll('=', '');
          return http.Response(
            jsonEncode({
              'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
              'refresh_token': 'test',
              'token_type': 'bearer',
              'expires_in': 3600,
              'user': {
                'id': '00000000-0000-4000-8000-000000000101',
                'aud': 'authenticated',
                'role': 'authenticated',
                'app_metadata': <String, dynamic>{},
                'user_metadata': <String, dynamic>{},
                'created_at': '2026-01-01T00:00:00Z',
              },
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/employes') {
          return http.Response(
            jsonEncode({
              'id': 'employe',
              'prenom': 'Alice',
              'nom': 'Martin',
              'email': 'alice@example.invalid',
              'role': role,
              'actif': true,
              'date_entree': '2026-01-01',
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.startsWith(
          '/storage/v1/object/avatars-profils/',
        )) {
          if (request.method == 'POST') {
            cheminsEcrits.add(request.url.path);
            final corps = request.bodyBytes;
            var debut = 0;
            while (debut < corps.length - 1 &&
                !(corps[debut] == 0xff && corps[debut + 1] == 0xd8)) {
              debut++;
            }
            var fin = corps.length - 2;
            while (fin > debut &&
                !(corps[fin] == 0xff && corps[fin + 1] == 0xd9)) {
              fin--;
            }
            photo = Uint8List.fromList(corps.sublist(debut, fin + 2));
            return http.Response(
              jsonEncode({'Key': 'avatars-profils/employe/avatar.jpg'}),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (erreurPhoto || bucketAbsent || photo == null) {
            return http.Response(
              jsonEncode({
                'message': bucketAbsent
                    ? 'Bucket not found'
                    : erreurPhoto
                    ? 'Stockage indisponible'
                    : 'Object not found',
              }),
              erreurPhoto ? 500 : 404,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response.bytes(
            photo!,
            200,
            request: request,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        throw StateError(
          'Requête inattendue : ${request.method} ${request.url.path}',
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'alice@example.invalid',
      password: 'mot-de-passe-test',
    );
  });

  setUp(() {
    photo = null;
    erreurPhoto = false;
    bucketAbsent = false;
    cheminsEcrits.clear();
  });

  test('charge le profil connecté', () async {
    final employe = await Supa.getEmployeConnecte();
    expect(employe?.prenom, 'Alice');
  });

  for (final profil in [
    'ADMINISTRATEUR',
    'PROPRIETAIRE',
    'GESTIONNAIRE',
    'VENDEUR',
    'LIVREUR',
  ]) {
    testWidgets('ouvre le profil $profil depuis son avatar', (tester) async {
      role = profil;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(56),
              child: AvatarProfil(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Profil utilisateur'));
      await tester.pumpAndSettle();
      expect(find.text('Mon profil'), findsOneWidget);
      expect(find.text('Alice Martin'), findsOneWidget);
      expect(find.text('alice@example.invalid'), findsOneWidget);
      expect(find.text('Importer une photo'), findsOneWidget);
    });
  }

  testWidgets('affiche le profil sous l’avatar et ferme au clic extérieur', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: const [AvatarProfil()]),
          body: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final avatar = tester.getRect(find.byType(AvatarEmploye).first);
    await tester.tap(find.byTooltip('Profil utilisateur'));
    await tester.pumpAndSettle();
    final profil = tester.getRect(find.byType(ProfilPage));
    expect(profil.right, closeTo(avatar.right, 0.1));
    expect(profil.top, greaterThan(avatar.bottom));
    expect(profil.width, lessThanOrEqualTo(360));
    await tester.tapAt(const Offset(10, 500));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilPage), findsNothing);
  });

  testWidgets('importe et affiche une photo personnelle', (tester) async {
    final ancienSelecteur = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _SelecteurPhoto();
    addTearDown(() => ImagePickerPlatform.instance = ancienSelecteur);
    await tester.pumpWidget(const MaterialApp(home: ProfilPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importer une photo'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();
    expect(cheminsEcrits, [
      '/storage/v1/object/avatars-profils/employe/avatar.jpg',
    ]);
    expect(image.decodeJpg(photo!), isNotNull);
    expect(find.text('Photo de profil mise à jour.'), findsOneWidget);
    expect(
      tester.widget<CircleAvatar>(find.byType(CircleAvatar)).foregroundImage,
      isA<MemoryImage>(),
    );
  });

  testWidgets('signale une erreur de chargement de photo', (tester) async {
    erreurPhoto = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AvatarEmploye(employeId: 'employe')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Photo de profil indisponible'), findsOneWidget);
    await expectLater(
      Supa.chargerAvatarProfil('employe'),
      throwsA(isA<StorageException>()),
    );
  });

  test('ne masque pas un bucket absent comme une photo absente', () async {
    expect(await Supa.chargerAvatarProfil('employe'), isNull);
    bucketAbsent = true;
    await expectLater(
      Supa.chargerAvatarProfil('employe'),
      throwsA(isA<StorageException>()),
    );
  });
}
