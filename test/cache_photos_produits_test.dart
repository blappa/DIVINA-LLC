import 'package:divina_shopping/cache_photos_produits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('uses the same disk cache key for refreshed signed URLs', () {
    const chemin =
        'https://project.supabase.co/storage/v1/object/sign/divina-images/articles/1.jpg';
    expect(
      cleCachePhotoProduit('$chemin?token=first'),
      cleCachePhotoProduit('$chemin?token=second'),
    );
    expect(
      cleCachePhotoProduit('$chemin?download=1&token=first'),
      '$chemin?download=1',
    );
  });
}
