/// Field verification of a place is stored as `verification_evidence`: a place
/// shows the "تم التحقق ميدانياً ✓" badge when it is published and this text is
/// not empty (PlacesRecord.isGenuinelyVerified). Admins switch it on and off;
/// the text is generated so nobody has to type it.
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
