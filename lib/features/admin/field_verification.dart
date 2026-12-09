/// Format of the `verification_evidence` text behind the "Visited by ONEWAY"
/// badge. Since 2026-12-08 the server writes it when a field visit is recorded
/// (firebase/functions/field_visits.js, evidenceText, same format); the app no
/// longer writes it. Kept to read older evidence and to pin the format in tests.
String fieldVerificationEvidence({String notes = '', DateTime? at}) {
  final d = at ?? DateTime.now();
  final date =
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final base = 'تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ $date';
  final extra = notes.trim();
  return extra.isEmpty ? base : '$base — $extra';
}

/// Text after the generated prefix, for editing the notes again.
String fieldVerificationNotes(String evidence) {
  final i = evidence.indexOf(' — ');
  if (evidence.startsWith('تم الفحص الميداني بواسطة فريق ONEWAY')) {
    return i < 0 ? '' : evidence.substring(i + 3);
  }
  return evidence; // older free-text evidence: keep it as the notes
}
