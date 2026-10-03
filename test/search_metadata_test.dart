import 'package:artisanx/models/product_model.dart';
import 'package:artisanx/models/search_metadata.dart';
import 'package:artisanx/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';

ProductModel _product({List<String> tags = const []}) => ProductModel(
      id: 1,
      name: 'Beautiful Blue Vase',
      description: 'Handmade blue pottery vase',
      price: 710,
      category: 'Pottery',
      stock: 15,
      state: 'Rajasthan',
      sellerId: 1,
      sellerName: 'Asha',
      sellerLocation: 'Rajasthan',
      imageUrl: '',
      tags: tags,
      material: 'Natural Clay',
    );

void main() {
  group('SearchMetadata.normalizeList', () {
    test('trims, collapses whitespace, drops empties and duplicates, keeps order', () {
      expect(
        SearchMetadata.normalizeList(['  #मिट्टी ', '', '#नीला   रंग', '#मिट्टी', '#Blue', '#blue', '   ']),
        ['#मिट्टी', '#नीला रंग', '#Blue'],
      );
    });

    test('comma-separated field text becomes a list', () {
      expect(SearchMetadata.splitCommaList('हाथ से बना,  नीला रंग , , हाथ से बना'), ['हाथ से बना', 'नीला रंग']);
      expect(SearchMetadata.splitCommaList(''), isEmpty);
    });
  });

  group('SearchMetadata.build', () {
    test('real origin and features survive', () {
      expect(
        SearchMetadata.build(origin: ' Jaipur,  Rajasthan ', featuresText: 'Handmade, Blue glaze, Handmade'),
        {'origin': 'Jaipur, Rajasthan', 'features': ['Handmade', 'Blue glaze']},
      );
    });

    test('origin only, or features only', () {
      expect(SearchMetadata.build(origin: 'Jaipur'), {'origin': 'Jaipur', 'features': <String>[]});
      expect(SearchMetadata.build(featuresText: 'Handmade'), {'features': ['Handmade']});
    });

    test('nothing real -> null (never invented)', () {
      expect(SearchMetadata.build(), isNull);
      expect(SearchMetadata.build(origin: '   ', featuresText: ' , , '), isNull);
    });
  });

  group('POST /api/products/ body', () {
    test('sends normalized tags and the search metadata', () {
      final body = ApiService.productCreateBody(
        _product(tags: ['#मिट्टी', ' #मिट्टी ', '#jaipur', '']),
        searchMetadata: SearchMetadata.build(origin: 'Jaipur, Rajasthan', featuresText: 'Handmade, Blue'),
      );
      expect(body['tags'], ['#मिट्टी', '#jaipur']);
      expect(body['search_metadata'], {'origin': 'Jaipur, Rajasthan', 'features': ['Handmade', 'Blue']});
      // Visible fields unchanged: the "Made in" state is not replaced by the origin.
      expect(body['state'], 'Rajasthan');
      expect(body['material'], 'Natural Clay');
    });

    test('no metadata -> sent as null, product still publishable', () {
      final body = ApiService.productCreateBody(_product());
      expect(body['search_metadata'], isNull);
      expect(body['tags'], isEmpty);
      expect(body['name'], 'Beautiful Blue Vase');
    });
  });

  test('customer product parsing ignores any internal metadata in a response', () {
    final p = ProductModel.fromJson({
      'id': 1, 'name': 'Vase', 'price': '710.00', 'search_metadata': {'origin': 'Jaipur'},
    });
    expect(p.name, 'Vase');
    expect(p.toJson().containsKey('search_metadata'), isFalse);
  });
}
