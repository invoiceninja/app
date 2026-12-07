import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/static/built_in_designs_catalog.dart';
import 'package:admin/domain/design_picker_options.dart';

Design _design(
  String id,
  String name, {
  bool isCustom = true,
  bool isTemplate = false,
  List<String> entities = const [],
  DesignTemplate template = const DesignTemplate(),
}) => Design(
  id: id,
  name: name,
  isCustom: isCustom,
  isActive: true,
  isTemplate: isTemplate,
  isFree: true,
  entities: entities,
  template: template,
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
);

const _builtIns = [
  (id: 'b_clean', name: 'Clean', isFree: true),
  (id: 'b_plain', name: 'Plain', isFree: true),
];

// A plain design saved by AP2's designer, which records where it is offered.
final _plain = _design('d_plain', 'My design', entities: ['invoice', 'quote']);
// A statement template: the server stores it with the entity `client`.
final _statement = _design(
  't_stmt',
  'Color statement',
  isTemplate: true,
  entities: ['client'],
);
final _deliveryNote = _design(
  't_dn',
  'Packing slip',
  isTemplate: true,
  entities: ['invoice'],
);
final _receipt = _design(
  't_rcpt',
  'Swift receipt',
  isTemplate: true,
  entities: ['payment'],
);
final _all = [_plain, _statement, _deliveryNote, _receipt];

List<String> _ids(
  DesignPickerUse use, {
  List<Design>? designs,
  String? currentId,
}) => [
  for (final o in designPickerOptions(
    use: use,
    designs: designs ?? _all,
    currentId: currentId,
    builtIns: _builtIns,
  ))
    o.id,
];

void main() {
  group('statement', () {
    test('offers a template written for clients (stored as `client`, the '
        'server has no `statement` entity)', () {
      expect(_ids(DesignPickerUse.statement), contains('t_stmt'));
    });

    test('offers built-ins and plain designs, whatever their entities — '
        'Client\\Statement renders any non-template through getDesign()', () {
      expect(
        _ids(DesignPickerUse.statement),
        containsAll(['b_clean', 'b_plain', 'd_plain']),
      );
    });

    final visual = _design(
      'd_visual',
      'Visual',
      entities: ['invoice', 'quote', 'credit', 'purchase_order'],
      template: const DesignTemplate(
        blocks: [
          DesignBlock(
            id: 'b1',
            type: 'text',
            gridPosition: GridPosition(x: 0, y: 0, w: 12, h: 1),
            properties: {'content': 'Hi'},
          ),
        ],
      ),
    );

    test('leaves out a visual design: Client\\Statement never reads its '
        'blocks, so it prints a blank statement', () {
      final designs = [..._all, visual];
      expect(
        _ids(DesignPickerUse.statement, designs: designs),
        isNot(contains('d_visual')),
      );
      expect(
        _ids(DesignPickerUse.invoice, designs: designs),
        contains('d_visual'),
      );
    });

    test('a visual design already saved stays, marked', () {
      final saved = designPickerOptions(
        use: DesignPickerUse.statement,
        designs: [..._all, visual],
        currentId: 'd_visual',
      ).singleWhere((o) => o.id == 'd_visual');
      expect(saved.ignored, isTrue);
    });

    test('leaves out templates for other records', () {
      final ids = _ids(DesignPickerUse.statement);
      expect(ids, isNot(contains('t_dn')));
      expect(ids, isNot(contains('t_rcpt')));
    });
  });

  group('delivery note', () {
    test('offers only templates for invoices — the server ignores anything '
        'else and prints the invoice design', () {
      expect(_ids(DesignPickerUse.deliveryNote), ['t_dn']);
    });

    test('a bundled server built-in is not offered either', () {
      final bundledBuiltIn = _design('b_clean', 'Clean', isCustom: false);
      expect(
        _ids(DesignPickerUse.deliveryNote, designs: [..._all, bundledBuiltIn]),
        ['t_dn'],
      );
    });
  });

  group('receipt and refund', () {
    for (final use in [
      DesignPickerUse.paymentReceipt,
      DesignPickerUse.paymentRefund,
    ]) {
      test('${use.name} offers only templates for payments', () {
        expect(_ids(use), ['t_rcpt']);
      });
    }
  });

  test('a template naming no entities is offered in every picker, as '
      'before — the server checks only is_template', () {
    final bare = _design('t_bare', 'Bare template', isTemplate: true);
    for (final use in DesignPickerUse.values) {
      expect(
        _ids(use, designs: [..._all, bare]),
        contains('t_bare'),
        reason: use.name,
      );
    }
  });

  group('documents', () {
    test(
      'invoice: built-ins plus custom designs naming invoices or nothing',
      () {
        final unscoped = _design('d_any', 'Anything');
        final poOnly = _design('d_po', 'PO only', entities: ['purchase_order']);
        final ids = _ids(
          DesignPickerUse.invoice,
          designs: [..._all, unscoped, poOnly],
        );
        expect(ids, containsAll(['b_clean', 'b_plain', 'd_plain', 'd_any']));
        expect(ids, contains('t_dn')); // a template that lists invoice
        expect(ids, isNot(contains('d_po')));
        expect(ids, isNot(contains('t_stmt')));
      },
    );

    test('purchase order matches on `purchase_order`', () {
      final po = _design('d_po', 'PO only', entities: ['purchase_order']);
      final ids = _ids(DesignPickerUse.purchaseOrder, designs: [..._all, po]);
      expect(ids, contains('d_po'));
      expect(ids, isNot(contains('d_plain')));
    });
  });

  group('saved value', () {
    test('a built-in saved as the delivery note design stays selected, '
        'marked ignored', () {
      final options = designPickerOptions(
        use: DesignPickerUse.deliveryNote,
        designs: _all,
        currentId: 'b_clean',
        builtIns: _builtIns,
      );
      expect(
        options,
        contains(
          const DesignPickerOption(id: 'b_clean', name: 'Clean', ignored: true),
        ),
      );
    });

    test('a plain design saved as the receipt design is marked ignored', () {
      final options = designPickerOptions(
        use: DesignPickerUse.paymentReceipt,
        designs: _all,
        currentId: 'd_plain',
        builtIns: _builtIns,
      );
      expect(options.singleWhere((o) => o.id == 'd_plain').ignored, isTrue);
    });

    test('a template for other records stays selected and is not marked '
        'ignored — the server still renders it', () {
      final options = designPickerOptions(
        use: DesignPickerUse.paymentReceipt,
        designs: _all,
        currentId: 't_dn',
        builtIns: _builtIns,
      );
      expect(options.singleWhere((o) => o.id == 't_dn').ignored, isFalse);
    });

    test('a design filtered out of a document picker stays selected', () {
      final po = _design('d_po', 'PO only', entities: ['purchase_order']);
      final options = designPickerOptions(
        use: DesignPickerUse.invoice,
        designs: [..._all, po],
        currentId: 'd_po',
        builtIns: _builtIns,
      );
      expect(options.singleWhere((o) => o.id == 'd_po').ignored, isFalse);
    });

    test('an id nothing names is not invented', () {
      expect(
        _ids(DesignPickerUse.deliveryNote, currentId: 'gone'),
        isNot(contains('gone')),
      );
    });

    test('nothing is marked ignored when the value is usable', () {
      final options = designPickerOptions(
        use: DesignPickerUse.deliveryNote,
        designs: _all,
        currentId: 't_dn',
        builtIns: _builtIns,
      );
      expect(options.any((o) => o.ignored), isFalse);
    });
  });

  group('built-ins', () {
    // What a server returns, under a hash salt of its own.
    final server = [
      _design('srv_clean', 'Clean', isCustom: false),
      _design('srv_bold', 'Bold', isCustom: false),
    ];

    test('are listed once, with the ids the server sent', () {
      final options = designPickerOptions(
        use: DesignPickerUse.invoice,
        designs: server,
      );
      expect(options.map((o) => o.id), ['srv_bold', 'srv_clean']);
    });

    test('come from the catalog until the server has sent its own', () {
      final options = designPickerOptions(
        use: DesignPickerUse.invoice,
        designs: [_plain],
      );
      expect(options, hasLength(kBuiltInDesigns.length + 1));
    });

    test('a saved id no server can read says so, under its old name', () {
      for (final MapEntry(:key, :value)
          in kUnreadableBuiltInDesignIds.entries) {
        final saved = designPickerOptions(
          use: DesignPickerUse.invoice,
          designs: server,
          currentId: key,
        ).singleWhere((o) => o.id == key);
        expect(saved.ignored, isTrue);
        expect(saved.name, value);
      }
      expect(
        kBuiltInDesigns
            .map((d) => d.id)
            .toSet()
            .intersection(kUnreadableBuiltInDesignIds.keys.toSet()),
        isEmpty,
      );
    });
  });

  test('the blank row leads, then names in order', () {
    final options = designPickerOptions(
      use: DesignPickerUse.statement,
      designs: _all,
      blankName: '—',
      builtIns: _builtIns,
    );
    expect(options.first, const DesignPickerOption(id: '', name: '—'));
    final names = options.skip(1).map((o) => o.name.toLowerCase()).toList();
    expect(names, [...names]..sort());
  });
}
