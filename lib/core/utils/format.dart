/// `1,284` from 1284. British thousands separator, no locale package needed.
String grouped(int n) {
  final String s = n.abs().toString();
  final StringBuffer b = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return n < 0 ? '-$b' : b.toString();
}

/// `2 topics`, `1 topic`.
String plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// `08:30` from minutes after midnight.
String clock(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

/// The part of speech as the interface prints it.
String posLabel(String pos) => switch (pos) {
  'adj' => 'adjective',
  'adv' => 'adverb',
  'intj' => 'interjection',
  'prep' => 'preposition',
  'conj' => 'conjunction',
  'pron' => 'pronoun',
  'det' => 'determiner',
  'num' => 'numeral',
  _ => pos,
};

/// The band chip label: COMMON / UNCOMMON / RARE, never a number.
String bandLabel(String band) => switch (band) {
  'core' || 'everyday' => 'COMMON',
  'well_read' => 'UNCOMMON',
  _ => 'RARE',
};

const List<String> _months = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Relative backup age for Data and Settings: `today`, `yesterday`, `3 days ago`,
/// or a short date for older backups.
String backupAgo(DateTime at, {DateTime? now}) {
  final DateTime localAt = at.toLocal();
  final DateTime localNow = (now ?? DateTime.now()).toLocal();
  final DateTime dAt = DateTime(localAt.year, localAt.month, localAt.day);
  final DateTime dNow = DateTime(localNow.year, localNow.month, localNow.day);
  final int days = dNow.difference(dAt).inDays;
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  if (days < 30) return '$days days ago';
  final String shortDate = '${localAt.day} ${_months[localAt.month - 1]}';
  return localAt.year == localNow.year ? shortDate : '$shortDate ${localAt.year}';
}

/// Day header for History: `Today`, `Yesterday`, or `2 Dec` / `2 Dec 2025`.
String dayGroupLabel(DateTime at, {DateTime? now}) {
  final DateTime localAt = at.toLocal();
  final DateTime localNow = (now ?? DateTime.now()).toLocal();
  final DateTime dAt = DateTime(localAt.year, localAt.month, localAt.day);
  final DateTime dNow = DateTime(localNow.year, localNow.month, localNow.day);
  final int days = dNow.difference(dAt).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  final String shortDate = '${localAt.day} ${_months[localAt.month - 1]}';
  return localAt.year == localNow.year ? shortDate : '$shortDate ${localAt.year}';
}

/// Short local date + 24h time for History timestamps (`01:42`).
String timeOfDayClock(DateTime at) {
  final DateTime local = at.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
