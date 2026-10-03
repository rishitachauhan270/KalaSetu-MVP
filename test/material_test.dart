import 'package:artisanx/models/product_model.dart';
import 'package:artisanx/services/api_service.dart';
import 'package:artisanx/services/material_translator.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake Bhashini: records calls, returns a scripted answer.
class _FakeTranslate {
  final String? answer;
  final bool fail;
  final List<String> calls = [];

  _FakeTranslate({this.answer, this.fail = false});

  Future<String?> call(String text) async {
    calls.add(text);
    if (fail) throw Exception('network down');
    return answer;
  }
}

ProductModel _product({String? material}) => ProductModel(
      id: 1,
      name: 'Blue Vase',
      description: 'A vase',
      price: 710,
      category: 'Pottery',
      stock: 15,
      state: 'Rajasthan',
      sellerId: 1,
      sellerName: 'Asha',
      sellerLocation: 'Rajasthan',
      imageUrl: '',
      material: material,
    );

void main() {
  group('MaterialTranslator: deterministic craft materials (A-D)', () {
    test('required mappings, never sent to Bhashini', () async {
      final expected = {
        'प्राकृतिक मिट्टी': 'Natural Clay',
        'मिट्टी': 'Clay',
        'बांस': 'Bamboo',
        'बाँस': 'Bamboo',
        'लकड़ी': 'Wood',
        'सूती': 'Cotton',
        'कपास': 'Cotton',
        'रेशम': 'Silk',
        'जूट': 'Jute',
        'पीतल': 'Brass',
        'सूती कपड़ा': 'Cotton Fabric',
      };
      for (final entry in expected.entries) {
        final fake = _FakeTranslate(answer: 'WRONG');
        expect(await MaterialTranslator.toEnglish(entry.key, translate: fake.call), entry.value,
            reason: entry.key);
        expect(fake.calls, isEmpty, reason: entry.key);
      }
    });

    test('surrounding whitespace and punctuation are tolerated', () async {
      for (final text in ['  प्राकृतिक मिट्टी  ', 'प्राकृतिक मिट्टी।', '"मिट्टी",', 'प्राकृतिक  मिट्टी']) {
        expect(MaterialTranslator.translateKnown(text), isNotNull, reason: text);
      }
      expect(MaterialTranslator.translateKnown('प्राकृतिक मिट्टी।'), 'Natural Clay');
    });

    test('nukta written as one code point or two maps the same', () {
      expect(MaterialTranslator.translateKnown('लकड़ी'), 'Wood');
      expect(MaterialTranslator.translateKnown('लकड़ी'), 'Wood');
    });

    test('Hindi / transliteration alternatives use the mapped one', () {
      expect(MaterialTranslator.translateKnown('प्राकृतिक मिट्टी / Prakritik mitti'), 'Natural Clay');
    });
  });

  group('MaterialTranslator: fallbacks (E, F)', () {
    test('E. unknown material uses the existing Bhashini path', () async {
      final fake = _FakeTranslate(answer: 'Terracotta with red oxide');
      expect(await MaterialTranslator.toEnglish('लाल ऑक्साइड वाली टेराकोटा', translate: fake.call),
          'Terracotta with red oxide');
      expect(fake.calls, ['लाल ऑक्साइड वाली टेराकोटा']);
    });

    test('F. translation failure keeps the original words', () async {
      for (final fake in [_FakeTranslate(fail: true), _FakeTranslate(answer: null), _FakeTranslate(answer: '  ')]) {
        expect(await MaterialTranslator.toEnglish('काँच के मोती', translate: fake.call), 'काँच के मोती');
      }
    });

    test('no material -> null, nothing invented', () async {
      final fake = _FakeTranslate(answer: 'Terracotta Clay');
      for (final empty in [null, '', '   ']) {
        expect(await MaterialTranslator.toEnglish(empty, translate: fake.call), isNull);
      }
      expect(fake.calls, isEmpty);
    });

    test('already-English material is kept as-is', () async {
      final fake = _FakeTranslate(answer: 'x');
      expect(await MaterialTranslator.toEnglish('Natural Clay', translate: fake.call), 'Natural Clay');
      expect(fake.calls, isEmpty);
    });
  });

  group('ProductModel material (J, M)', () {
    test('null / blank / absent material stays null — never "Terracotta"', () {
      for (final json in [
        <String, dynamic>{'id': 1, 'name': 'x', 'price': 1},
        <String, dynamic>{'id': 1, 'name': 'x', 'price': 1, 'material': null},
        <String, dynamic>{'id': 1, 'name': 'x', 'price': 1, 'material': '  '},
      ]) {
        expect(ProductModel.fromJson(json).material, isNull, reason: '$json');
      }
      expect(_product().material, isNull);
    });

    test('stored material is parsed as-is', () {
      expect(ProductModel.fromJson({'id': 1, 'name': 'x', 'price': 1, 'material': 'Bamboo'}).material, 'Bamboo');
    });
  });

  test('N (client side). Hindi material -> translation -> request body -> server JSON -> customer model',
      () async {
    final english = await MaterialTranslator.toEnglish('प्राकृतिक मिट्टी', translate: _FakeTranslate().call);
    final body = ApiService.productCreateBody(_product(material: english));
    expect(body['material'], 'Natural Clay');
    // Tags are sent since the search-metadata stage; this product has none.
    expect(body['tags'], isEmpty);
    expect(body['search_metadata'], isNull);

    // What GET /api/products/{id} returns for that stored product.
    final customer = ProductModel.fromJson({
      'id': 43, 'name': 'Blue Vase', 'price': '710.00', 'stock': 15, 'material': body['material'],
    });
    expect(customer.material, 'Natural Clay');
  });

  test('request body sends null material when none was named', () {
    final body = ApiService.productCreateBody(_product());
    expect(body.containsKey('material'), isTrue);
    expect(body['material'], isNull);
  });
}
