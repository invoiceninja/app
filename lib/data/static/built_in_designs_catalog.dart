/// Built-in Invoice Ninja design templates.
///
/// Hardcoded fallback for the design pickers so they render before the
/// bundled `data[0].company.designs` payload (the authoritative source of
/// truth, fetched via `/api/v1/login?first_load=true` / `/refresh`) lands in
/// Drift.
///
/// **A stand-in, never shown beside the server's own list.** The ids are the
/// server's built-ins (rows 1–11 of its `designs` table) under its default hash
/// salt; a self-hosted server with a salt of its own has others, so once the
/// bundle carries built-ins these are dropped rather than merged by id.
library;

typedef BuiltInDesign = ({String id, String name, bool isFree});

const kBuiltInDesigns = <BuiltInDesign>[
  // Free templates (admin-portal calls these "Free Designs")
  (id: 'VolejRejNm', name: 'Plain', isFree: true),
  (id: 'Wpmbk5ezJn', name: 'Clean', isFree: true),
  (id: 'Opnel5aKBz', name: 'Bold', isFree: true),
  (id: 'wMvbmOeYAl', name: 'Modern', isFree: true),

  // Paid templates
  (id: '4openRe7Az', name: 'Business', isFree: false),
  (id: 'WJxbojagwO', name: 'Creative', isFree: false),
  (id: 'k8mep2bMyJ', name: 'Elegant', isFree: false),
  (id: 'l4zbq2dprO', name: 'Hipster', isFree: false),
  (id: 'yMYerEdOBQ', name: 'Playful', isFree: false),
  (id: 'gl9avmeG1v', name: 'Tech', isFree: false),
  (id: '7LDdwRb1YK', name: 'Calm', isFree: false),
];

/// Ids this app once offered for built-ins that no server can read: nine of
/// the catalog's ids were made up, and the pickers listed them beside the
/// server's own. A company that picked one still has it saved, and the server
/// falls back or fails on it, so a picker holding one says to choose again.
const Map<String, String> kUnreadableBuiltInDesignIds = {
  'Vnalrejny5': 'Bold',
  'Volejvenm9': 'Modern',
  'Wpmbk5ezJp': 'Business',
  'Wpmbk5ezJq': 'Creative',
  'Wpmbk5ezJr': 'Elegant',
  'Wpmbk5ezJs': 'Hipster',
  'Wpmbk5ezJt': 'Playful',
  'Wpmbk5ezJu': 'Tech',
  'Wpmbk5ezJv': 'Calm',
};

/// Quick id → display name lookup. Populated lazily from [kBuiltInDesigns].
final Map<String, String> kBuiltInDesignNamesById = {
  for (final d in kBuiltInDesigns) d.id: d.name,
};
