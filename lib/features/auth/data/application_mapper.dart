import '../domain/registration.dart';

StoreApplication applicationFromJson(Map<String, dynamic> row) =>
    StoreApplication(
      id: row['id'],
      name: row['full_name'],
      email: row['email'],
      storeName: row['store_name'],
      status: ApplicationStatus.values.byName(row['status']),
      createdAt: DateTime.parse(row['created_at']),
      rejectionReason: row['rejection_reason'],
    );
