class Ad {
  final int id;
  final String title;
  final String description;
  final String imageUrl;
  final int durationSeconds;
  final DateTime? startDate;
  final DateTime? endDate;

  Ad({
    required this.id,
    required this.title,
    required this.description,
    required this.imageUrl,
    this.durationSeconds = 10,
    this.startDate,
    this.endDate,
  });

  factory Ad.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(String? dateStr) {
      if (dateStr == null || dateStr.isEmpty) return null;
      try {
        return DateTime.parse(dateStr);
      } catch (e) {
        return null;
      }
    }

    return Ad(
      id: json['ID'],
      title: json['title'],
      description: json['description'],
      imageUrl: json['image_url'],
      durationSeconds: json['duration_seconds'] ?? 10,
      startDate: parseDate(json['start_date']),
      endDate: parseDate(json['end_date']),
    );
  }

  // Check if ad should be displayed based on current date/time
  bool isCurrentlyActive() {
    final now = DateTime.now();
    if (startDate != null && now.isBefore(startDate!)) {
      return false;
    }
    if (endDate != null && now.isAfter(endDate!)) {
      return false;
    }
    return true;
  }
}
