import 'package:json_annotation/json_annotation.dart';

part 'customer_model.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Customer {
  final String id;
  final String tenantId;
  final String? branchId;
  final String name;
  final String? phone;
  final String? email;
  final int loyaltyPoints;
  final double creditLimit;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Customer({
    required this.id,
    required this.tenantId,
    this.branchId,
    required this.name,
    this.phone,
    this.email,
    this.loyaltyPoints = 0,
    this.creditLimit = 0,
    this.createdAt,
    this.updatedAt,
  });

  /// The same customer with a new name and phone. Everything else stays.
  Customer withContact({required String name, String? phone}) => Customer(
    id: id,
    tenantId: tenantId,
    branchId: branchId,
    name: name,
    phone: phone,
    email: email,
    loyaltyPoints: loyaltyPoints,
    creditLimit: creditLimit,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  factory Customer.fromMap(Map<String, dynamic> map) => _$CustomerFromJson(map);

  Map<String, dynamic> toMap() => _$CustomerToJson(this);
}
