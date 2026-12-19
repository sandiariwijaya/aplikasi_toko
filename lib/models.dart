import 'utils/format.dart';

int _i(Object? v) => v == null ? 0 : (v is int ? v : (v is num ? v.round() : int.tryParse(v.toString()) ?? 0));
double _d(Object? v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse(v.toString()) ?? 0);
String _s(Object? v) => v?.toString() ?? '';

class AppUser {
  final int id;
  final String name;
  final String username;
  final String role; // owner | kasir
  final bool active;
  final String pass;
  final String salt;
  AppUser({required this.id, required this.name, required this.username, required this.role, this.active = true, this.pass = '', this.salt = ''});

  bool get isOwner => role == 'owner';

  static const Map<String, String> roleLabels = {'owner': 'Owner', 'admin': 'Admin', 'kasir': 'Kasir', 'gudang': 'Gudang'};
  String get roleLabel => roleLabels[role] ?? role;

  factory AppUser.fromMap(Map<String, Object?> m) => AppUser(
        id: _i(m['id']),
        name: _s(m['name']),
        username: _s(m['username']),
        role: _s(m['role']),
        active: _i(m['active']) == 1,
        pass: _s(m['pass']),
        salt: _s(m['salt']),
      );
}

class Category {
  final int id;
  final String name;
  final int count;
  Category(this.id, this.name, [this.count = 0]);
}

class Product {
  int? id;
  String barcode;
  String name;
  int? categoryId;
  String category;
  String unit;
  int buyPrice;
  int sellPrice;
  double stock;
  double minStock;
  bool active;
  String photo; // path file foto barang
  String expiry; // kadaluwarsa terdekat (yyyy-MM-dd) dari batch yang masih ada
  String expiryIn = ''; // kadaluwarsa untuk stok yang ditambahkan lewat form
  int? parentId; // varian: id barang induk
  String variant; // varian: mis. "Merah / L"
  int? consignId; // konsinyasi: id supplier penitip (null = barang sendiri)
  List<ProductUnit> units = []; // multi-satuan (dimuat bila perlu)
  List<PriceTier> tiers = []; // harga bertingkat (dimuat bila perlu)

  Product({
    this.id,
    this.barcode = '',
    required this.name,
    this.categoryId,
    this.category = '',
    this.unit = 'pcs',
    this.buyPrice = 0,
    this.sellPrice = 0,
    this.stock = 0,
    this.minStock = 0,
    this.active = true,
    this.photo = '',
    this.expiry = '',
    this.parentId,
    this.variant = '',
    this.consignId,
  });

  bool get isConsign => consignId != null && consignId! > 0;
  String get fullName => variant.isEmpty ? name : '$name ($variant)';

  /// Harga per satuan dasar untuk jumlah [baseQty] (harga bertingkat / grosir)
  int priceForQty(double baseQty) {
    var best = sellPrice;
    var bestMin = 0.0;
    for (final t in tiers) {
      if (baseQty >= t.minQty && t.minQty >= bestMin && t.price > 0) {
        best = t.price;
        bestMin = t.minQty;
      }
    }
    return best;
  }

  bool get isLow => minStock > 0 && stock <= minStock;
  bool get isEmpty => stock <= 0;
  int get margin => sellPrice - buyPrice;
  double get marginPct => buyPrice <= 0 ? 0 : (sellPrice - buyPrice) * 100 / buyPrice;

  factory Product.fromMap(Map<String, Object?> m) => Product(
        id: _i(m['id']),
        barcode: _s(m['barcode']),
        name: _s(m['name']),
        categoryId: m['category_id'] == null ? null : _i(m['category_id']),
        category: _s(m['category']),
        unit: _s(m['unit']).isEmpty ? 'pcs' : _s(m['unit']),
        buyPrice: _i(m['buy_price']),
        sellPrice: _i(m['sell_price']),
        stock: _d(m['stock']),
        minStock: _d(m['min_stock']),
        active: _i(m['active']) == 1,
        photo: _s(m['photo']),
        expiry: _s(m['expiry']),
        parentId: m['parent_id'] == null || _i(m['parent_id']) <= 0 ? null : _i(m['parent_id']),
        variant: _s(m['variant']),
        consignId: m['consign_id'] == null || _i(m['consign_id']) <= 0 ? null : _i(m['consign_id']),
      );

  Map<String, Object?> toMap() => {
        'barcode': barcode.trim(),
        'name': name.trim(),
        'category_id': categoryId,
        'unit': unit.trim().isEmpty ? 'pcs' : unit.trim(),
        'buy_price': buyPrice,
        'sell_price': sellPrice,
        'stock': stock,
        'min_stock': minStock,
        'active': active ? 1 : 0,
        'photo': photo,
        'parent_id': parentId,
        'variant': variant.trim(),
        'consign_id': consignId,
      };

  Product copy() => Product(
        id: id,
        barcode: barcode,
        name: name,
        categoryId: categoryId,
        category: category,
        unit: unit,
        buyPrice: buyPrice,
        sellPrice: sellPrice,
        stock: stock,
        minStock: minStock,
        active: active,
        photo: photo,
        expiry: expiry,
        parentId: parentId,
        variant: variant,
        consignId: consignId,
      )
        ..expiryIn = expiryIn
        ..units = List.of(units)
        ..tiers = List.of(tiers);

  /// Sisa hari menuju kadaluwarsa terdekat (null = tidak ada tanggal)
  int? get daysToExpiry {
    if (expiry.isEmpty) return null;
    final d = DateTime.tryParse(expiry);
    if (d == null) return null;
    final now = DateTime.now();
    return DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  }
}

class Supplier {
  int? id;
  String name;
  String phone;
  String address;
  String note;
  Supplier({this.id, required this.name, this.phone = '', this.address = '', this.note = ''});

  factory Supplier.fromMap(Map<String, Object?> m) => Supplier(
        id: _i(m['id']),
        name: _s(m['name']),
        phone: _s(m['phone']),
        address: _s(m['address']),
        note: _s(m['note']),
      );

  Map<String, Object?> toMap() => {'name': name.trim(), 'phone': phone.trim(), 'address': address.trim(), 'note': note.trim()};
}

/// Baris keranjang (penjualan / pembelian)
class CartLine {
  final Product product;
  double qty;
  int price; // harga jual (penjualan) atau harga beli (pembelian)
  int discount; // diskon total baris (Rp)
  int? newSellPrice; // khusus pembelian: ubah harga jual
  String expiry; // khusus pembelian: tanggal kadaluwarsa barang yang datang
  bool specialPrice; // penjualan: memakai harga khusus pelanggan
  String unitName; // satuan jual (kosong = satuan dasar)
  double factor; // isi satuan dalam satuan dasar (mis. lusin = 12)
  bool manualPrice; // harga diubah manual -> harga bertingkat tidak dipakai
  int promoDisc; // potongan dari promo otomatis
  String promoLabel; // nama promo yang berlaku
  CartLine(this.product,
      {this.qty = 1,
      required this.price,
      this.discount = 0,
      this.newSellPrice,
      this.expiry = '',
      this.specialPrice = false,
      this.unitName = '',
      this.factor = 1,
      this.manualPrice = false,
      this.promoDisc = 0,
      this.promoLabel = ''});

  String get unit => unitName.isEmpty ? product.unit : unitName;
  double get baseQty => qty * factor;
  bool get isBaseUnit => unitName.isEmpty || factor == 1;
  int get gross => (price * qty).round();
  int get totalDisc => (discount + promoDisc) > gross ? gross : discount + promoDisc;
  int get subtotal => gross - totalDisc;
}

/// Satuan tambahan barang (mis. lusin = 12 pcs, karton = 40 pcs)
class ProductUnit {
  int? id;
  int productId;
  String name;
  double factor;
  String barcode;
  int price;
  ProductUnit({this.id, this.productId = 0, required this.name, required this.factor, this.barcode = '', this.price = 0});
  factory ProductUnit.fromMap(Map<String, Object?> m) => ProductUnit(
        id: _i(m['id']),
        productId: _i(m['product_id']),
        name: _s(m['name']),
        factor: _d(m['factor']) <= 0 ? 1 : _d(m['factor']),
        barcode: _s(m['barcode']),
        price: _i(m['price']),
      );
  Map<String, Object?> toMap() => {'product_id': productId, 'name': name.trim(), 'factor': factor, 'barcode': barcode.trim(), 'price': price};
}

/// Harga bertingkat / grosir: beli minimal [minQty] (satuan dasar) -> harga per satuan [price]
class PriceTier {
  int? id;
  int productId;
  double minQty;
  int price;
  PriceTier({this.id, this.productId = 0, required this.minQty, required this.price});
  factory PriceTier.fromMap(Map<String, Object?> m) =>
      PriceTier(id: _i(m['id']), productId: _i(m['product_id']), minQty: _d(m['min_qty']), price: _i(m['price']));
}

class SaleItem {
  final int productId;
  final String name;
  final String barcode;
  final String unit;
  final double qty;
  final int buyPrice;
  final int price;
  final int discount;
  final int subtotal;
  final double factor; // isi satuan (1 = satuan dasar)
  final String baseUnit;
  SaleItem({
    required this.productId,
    required this.name,
    this.barcode = '',
    this.unit = '',
    required this.qty,
    this.buyPrice = 0,
    required this.price,
    this.discount = 0,
    required this.subtotal,
    this.factor = 1,
    this.baseUnit = '',
  });

  double get baseQty => qty * factor;

  factory SaleItem.fromMap(Map<String, Object?> m) => SaleItem(
        productId: _i(m['product_id']),
        name: _s(m['name']),
        barcode: _s(m['barcode']),
        unit: _s(m['unit']),
        qty: _d(m['qty']),
        buyPrice: _i(m['buy_price']),
        price: _i(m['price']),
        discount: _i(m['discount']),
        subtotal: _i(m['subtotal']),
        factor: _d(m['factor']) <= 0 ? 1 : _d(m['factor']),
        baseUnit: _s(m['base_unit']),
      );
}

class Sale {
  final int id;
  final String invoiceNo;
  final DateTime createdAt;
  final String userName;
  final String customer;
  final int subtotal;
  final int discount;
  final int total;
  final int paid;
  final int change;
  final String method;
  final String note;
  final int status; // 0 normal, 1 dibatalkan
  final String voidReason;
  final int hpp;
  final int? customerId;
  final String payStatus;
  final int paidAmount;
  final String dueDate;
  final String delivery;
  final String address;
  final String phone;
  final int shipping;
  final int tax; // pajak (PPN) yang ditambahkan
  List<SaleItem> items;

  Sale({
    required this.id,
    required this.invoiceNo,
    required this.createdAt,
    this.userName = '',
    this.customer = '',
    required this.subtotal,
    this.discount = 0,
    required this.total,
    required this.paid,
    this.change = 0,
    this.method = 'Tunai',
    this.note = '',
    this.status = 0,
    this.voidReason = '',
    this.hpp = 0,
    List<SaleItem>? items,
    this.customerId,
    this.payStatus = 'lunas',
    this.paidAmount = -1,
    this.dueDate = '',
    this.delivery = 'diambil',
    this.address = '',
    this.phone = '',
    this.shipping = 0,
    this.tax = 0,
  }) : items = items ?? [];

  bool get isVoid => status == 1;
  bool get isCash => method.toLowerCase() == 'tunai';
  bool get isCredit => payStatus != 'lunas';
  bool get isDelivery => delivery == 'dikirim';
  /// Dibayar saat transaksi (tanpa cicilan)
  int get paidNow => paidAmount < 0 ? total : paidAmount;
  String get payLabel => switch (payStatus) {
        'sebagian' => 'DP / Sebagian',
        'piutang' => 'Piutang',
        'lunas_cicil' => 'Lunas (cicilan)',
        _ => 'Lunas',
      };
  int get profit => total - hpp;

  factory Sale.fromMap(Map<String, Object?> m) => Sale(
        id: _i(m['id']),
        invoiceNo: _s(m['invoice_no']),
        createdAt: parseDb(_s(m['created_at'])),
        userName: _s(m['user_name']),
        customer: _s(m['customer']),
        subtotal: _i(m['subtotal']),
        discount: _i(m['discount']),
        total: _i(m['total']),
        paid: _i(m['paid']),
        change: _i(m['change_amt']),
        method: _s(m['method']),
        note: _s(m['note']),
        status: _i(m['status']),
        voidReason: _s(m['void_reason']),
        hpp: _i(m['hpp']),
        customerId: m['customer_id'] == null ? null : _i(m['customer_id']),
        payStatus: _s(m['pay_status']).isEmpty ? 'lunas' : _s(m['pay_status']),
        paidAmount: m['paid_amount'] == null ? -1 : _i(m['paid_amount']),
        dueDate: _s(m['due_date']),
        delivery: _s(m['delivery']).isEmpty ? 'diambil' : _s(m['delivery']),
        address: _s(m['address']),
        phone: _s(m['phone']),
        shipping: _i(m['shipping']),
        tax: _i(m['tax']),
      );
}

class PurchaseItem {
  final int productId;
  final String name;
  final String unit;
  final double qty;
  final int buyPrice;
  final int subtotal;
  final String expiry;
  PurchaseItem({required this.productId, required this.name, this.unit = '', required this.qty, required this.buyPrice, required this.subtotal, this.expiry = ''});

  factory PurchaseItem.fromMap(Map<String, Object?> m) => PurchaseItem(
        productId: _i(m['product_id']),
        name: _s(m['name']),
        unit: _s(m['unit']),
        qty: _d(m['qty']),
        buyPrice: _i(m['buy_price']),
        subtotal: _i(m['subtotal']),
        expiry: _s(m['expiry']),
      );
}

class Purchase {
  final int id;
  final String invoiceNo;
  final String refNo;
  final DateTime createdAt;
  final String userName;
  final int? supplierId;
  final String supplierName;
  final int total;
  final String note;
  final int status;
  final String voidReason;
  final String payStatus;
  final int paidAmount;
  final String dueDate;
  List<PurchaseItem> items;

  Purchase({
    required this.id,
    required this.invoiceNo,
    this.refNo = '',
    required this.createdAt,
    this.userName = '',
    this.supplierId,
    this.supplierName = '',
    required this.total,
    this.note = '',
    this.status = 0,
    this.voidReason = '',
    List<PurchaseItem>? items,
    this.payStatus = 'lunas',
    this.paidAmount = -1,
    this.dueDate = '',
  }) : items = items ?? [];

  bool get isVoid => status == 1;
  bool get isCredit => payStatus != 'lunas';
  int get paidNow => paidAmount < 0 ? total : paidAmount;
  String get payLabel => switch (payStatus) {
        'sebagian' => 'DP / Sebagian',
        'hutang' => 'Hutang',
        'lunas_cicil' => 'Lunas (cicilan)',
        _ => 'Lunas',
      };

  factory Purchase.fromMap(Map<String, Object?> m) => Purchase(
        id: _i(m['id']),
        invoiceNo: _s(m['invoice_no']),
        refNo: _s(m['ref_no']),
        createdAt: parseDb(_s(m['created_at'])),
        userName: _s(m['user_name']),
        supplierId: m['supplier_id'] == null ? null : _i(m['supplier_id']),
        supplierName: _s(m['supplier_name']),
        total: _i(m['total']),
        note: _s(m['note']),
        status: _i(m['status']),
        voidReason: _s(m['void_reason']),
        payStatus: _s(m['pay_status']).isEmpty ? 'lunas' : _s(m['pay_status']),
        paidAmount: m['paid_amount'] == null ? -1 : _i(m['paid_amount']),
        dueDate: _s(m['due_date']),
      );
}

class Expense {
  final int id;
  final DateTime date;
  final String category;
  final int amount;
  final String note;
  final String userName;
  Expense({required this.id, required this.date, required this.category, required this.amount, this.note = '', this.userName = ''});

  factory Expense.fromMap(Map<String, Object?> m) => Expense(
        id: _i(m['id']),
        date: parseDb(_s(m['created_at'])),
        category: _s(m['category']),
        amount: _i(m['amount']),
        note: _s(m['note']),
        userName: _s(m['user_name']),
      );
}

class StockMove {
  final int id;
  final int productId;
  final String productName;
  final DateTime date;
  final String type; // jual | beli | opname | koreksi | batal-jual | batal-beli | awal | import
  final double qty;
  final double stockAfter;
  final String ref;
  final String userName;
  final String note;
  StockMove({
    required this.id,
    required this.productId,
    required this.productName,
    required this.date,
    required this.type,
    required this.qty,
    required this.stockAfter,
    this.ref = '',
    this.userName = '',
    this.note = '',
  });

  factory StockMove.fromMap(Map<String, Object?> m) => StockMove(
        id: _i(m['id']),
        productId: _i(m['product_id']),
        productName: _s(m['product_name']),
        date: parseDb(_s(m['created_at'])),
        type: _s(m['type']),
        qty: _d(m['qty']),
        stockAfter: _d(m['stock_after']),
        ref: _s(m['ref']),
        userName: _s(m['user_name']),
        note: _s(m['note']),
      );
}

class LogEntry {
  final int id;
  final DateTime date;
  final String userName;
  final String type;
  final String action;
  final String detail;
  LogEntry({required this.id, required this.date, required this.userName, required this.type, required this.action, this.detail = ''});

  factory LogEntry.fromMap(Map<String, Object?> m) => LogEntry(
        id: _i(m['id']),
        date: parseDb(_s(m['created_at'])),
        userName: _s(m['user_name']),
        type: _s(m['type']),
        action: _s(m['action']),
        detail: _s(m['detail']),
      );
}

class NameTotal {
  final String name;
  final int count;
  final int total;
  final double qty;
  NameTotal(this.name, this.count, this.total, [this.qty = 0]);
}

class DayTotal {
  final DateTime day;
  final int total;
  final int count;
  DayTotal(this.day, this.total, this.count);
}

class ReportData {
  final DateTime from;
  final DateTime to;
  int trxCount = 0;
  int gross = 0; // subtotal sebelum diskon nota
  int discount = 0;
  int total = 0; // penjualan bersih
  int hpp = 0;
  int expense = 0;
  int purchase = 0;
  int purchaseCount = 0;
  int voidCount = 0;
  int returnSales = 0; // nilai retur penjualan (uang/potongan ke pelanggan)
  int returnHpp = 0; // modal barang retur yang kembali ke stok (kondisi bagus)
  int returnCount = 0;
  int returnPurchase = 0; // nilai retur pembelian ke supplier
  double itemsSold = 0;
  List<NameTotal> byMethod = [];
  List<NameTotal> byCashier = [];
  List<NameTotal> topItems = [];
  List<NameTotal> expenseByCat = [];
  List<DayTotal> daily = [];

  ReportData(this.from, this.to);

  /// Penjualan setelah dikurangi retur
  int get netSales => total - returnSales;
  int get grossProfit => netSales - (hpp - returnHpp);
  int get net => grossProfit - expense;
  int get average => trxCount == 0 ? 0 : (total / trxCount).round();
  double get margin => netSales == 0 ? 0 : grossProfit * 100 / netSales;
}

// ============================ RETUR ============================
/// Baris isian retur (di form)
class ReturnLine {
  final int productId;
  final String name;
  final String unit;
  final double maxQty; // jumlah maksimal yang boleh diretur
  final int price; // nilai per satuan (harga jual bersih / harga beli)
  final int buyPrice;
  double qty;
  String cond; // bagus | rusak
  ReturnLine({
    required this.productId,
    required this.name,
    required this.unit,
    required this.maxQty,
    required this.price,
    required this.buyPrice,
    this.qty = 0,
    this.cond = 'bagus',
  });

  int get subtotal => (price * qty).round();
}

class ReturnItem {
  final int productId;
  final String name;
  final String unit;
  final double qty;
  final int price;
  final int buyPrice;
  final int subtotal;
  final String cond;
  ReturnItem({
    required this.productId,
    required this.name,
    this.unit = '',
    required this.qty,
    required this.price,
    this.buyPrice = 0,
    required this.subtotal,
    this.cond = 'bagus',
  });

  factory ReturnItem.fromMap(Map<String, Object?> m) => ReturnItem(
        productId: _i(m['product_id']),
        name: _s(m['name']),
        unit: _s(m['unit']),
        qty: _d(m['qty']),
        price: _i(m['price']),
        buyPrice: _i(m['buy_price']),
        subtotal: _i(m['subtotal']),
        cond: _s(m['cond']).isEmpty ? 'bagus' : _s(m['cond']),
      );
}

class ReturnDoc {
  final int id;
  final String no;
  final String type; // jual | beli
  final int? refId;
  final String refNo;
  final DateTime createdAt;
  final String userName;
  final String party; // pelanggan / supplier
  final int total;
  final String settle; // uang | tukar | potong | ganti
  final String note;
  final int status;
  final String voidReason;
  List<ReturnItem> items;

  ReturnDoc({
    required this.id,
    required this.no,
    required this.type,
    this.refId,
    this.refNo = '',
    required this.createdAt,
    this.userName = '',
    this.party = '',
    required this.total,
    this.settle = 'uang',
    this.note = '',
    this.status = 0,
    this.voidReason = '',
    List<ReturnItem>? items,
  }) : items = items ?? [];

  bool get isSale => type == 'jual';
  bool get isVoid => status == 1;

  static const Map<String, String> settleLabels = {
    'uang': 'Uang dikembalikan',
    'tukar': 'Tukar barang',
    'potong': 'Potong tagihan',
    'ganti': 'Diganti barang baru',
  };
  String get settleLabel => settleLabels[settle] ?? settle;

  factory ReturnDoc.fromMap(Map<String, Object?> m) => ReturnDoc(
        id: _i(m['id']),
        no: _s(m['return_no']),
        type: _s(m['type']),
        refId: m['ref_id'] == null ? null : _i(m['ref_id']),
        refNo: _s(m['ref_no']),
        createdAt: parseDb(_s(m['created_at'])),
        userName: _s(m['user_name']),
        party: _s(m['party']),
        total: _i(m['total']),
        settle: _s(m['settle']),
        note: _s(m['note']),
        status: _i(m['status']),
        voidReason: _s(m['void_reason']),
      );
}

// ============================ PELANGGAN, PIUTANG/HUTANG, KADALUWARSA ============================
class Customer {
  int? id;
  String name;
  String phone;
  String address;
  double discountPct;
  String note;
  final int priceCount;
  Customer({this.id, required this.name, this.phone = '', this.address = '', this.discountPct = 0, this.note = '', this.priceCount = 0});

  factory Customer.fromMap(Map<String, Object?> m) => Customer(
        id: _i(m['id']),
        name: _s(m['name']),
        phone: _s(m['phone']),
        address: _s(m['address']),
        discountPct: _d(m['discount_pct']),
        note: _s(m['note']),
        priceCount: _i(m['np']),
      );

  Map<String, Object?> toMap() =>
      {'name': name.trim(), 'phone': phone.trim(), 'address': address.trim(), 'discount_pct': discountPct, 'note': note.trim()};
}

/// Sisa piutang (penjualan) / hutang (pembelian) satu nota
class Balance {
  final String type; // piutang | hutang
  final int refId;
  final String refNo;
  final DateTime date;
  final String party;
  final int? partyId;
  final int total;
  final int paid; // dibayar saat transaksi + cicilan
  final int returned; // retur yang memotong tagihan
  final String dueDate;
  final String payStatus;
  Balance({
    required this.type,
    required this.refId,
    required this.refNo,
    required this.date,
    required this.party,
    this.partyId,
    required this.total,
    required this.paid,
    required this.returned,
    required this.dueDate,
    required this.payStatus,
  });

  int get remaining {
    final r = total - paid - returned;
    return r < 0 ? 0 : r;
  }

  bool get isOverdue => remaining > 0 && dueDate.isNotEmpty && dueDate.compareTo(dbDay(DateTime.now())) < 0;
  int? get daysToDue {
    final d = DateTime.tryParse(dueDate);
    if (d == null) return null;
    final now = DateTime.now();
    return DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  }

  factory Balance.fromMap(String type, Map<String, Object?> m) => Balance(
        type: type,
        refId: _i(m['id']),
        refNo: _s(m['invoice_no']),
        date: parseDb(_s(m['created_at'])),
        party: _s(m['party']),
        partyId: m['pid'] == null ? null : _i(m['pid']),
        total: _i(m['total']),
        paid: _i(m['paid0']) + _i(m['paid1']),
        returned: _i(m['ret']),
        dueDate: _s(m['due_date']),
        payStatus: _s(m['pay_status']),
      );
}

class Payment {
  final int id;
  final String type;
  final int refId;
  final String refNo;
  final String party;
  final int amount;
  final String method;
  final String note;
  final DateTime date;
  final String userName;
  final int status;
  Payment({
    required this.id,
    required this.type,
    required this.refId,
    this.refNo = '',
    this.party = '',
    required this.amount,
    this.method = '',
    this.note = '',
    required this.date,
    this.userName = '',
    this.status = 0,
  });

  bool get isVoid => status == 1;

  factory Payment.fromMap(Map<String, Object?> m) => Payment(
        id: _i(m['id']),
        type: _s(m['type']),
        refId: _i(m['ref_id']),
        refNo: _s(m['ref_no']),
        party: _s(m['party']),
        amount: _i(m['amount']),
        method: _s(m['method']),
        note: _s(m['note']),
        date: parseDb(_s(m['created_at'])),
        userName: _s(m['user_name']),
        status: _i(m['status']),
      );
}

/// Satu batch stok (kedatangan) dengan tanggal kadaluwarsa
class ExpiryRow {
  final int batchId;
  final int productId;
  final String name;
  final String unit;
  final String barcode;
  final int sellPrice;
  final int buyPrice;
  final String expiry;
  final double qty;
  final DateTime inDate;
  final String source;
  final String ref;
  ExpiryRow({
    required this.batchId,
    required this.productId,
    required this.name,
    this.unit = '',
    this.barcode = '',
    this.sellPrice = 0,
    this.buyPrice = 0,
    required this.expiry,
    required this.qty,
    required this.inDate,
    this.source = '',
    this.ref = '',
  });

  int? get daysLeft {
    final d = DateTime.tryParse(expiry);
    if (d == null) return null;
    final now = DateTime.now();
    return DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  }

  bool get isExpired => (daysLeft ?? 1) < 0;

  factory ExpiryRow.fromMap(Map<String, Object?> m) => ExpiryRow(
        batchId: _i(m['id']),
        productId: _i(m['product_id']),
        name: _s(m['name']),
        unit: _s(m['unit']),
        barcode: _s(m['barcode']),
        sellPrice: _i(m['sell_price']),
        buyPrice: _i(m['buy_price']),
        expiry: _s(m['expiry']),
        qty: _d(m['qty_left']),
        inDate: parseDb(_s(m['in_date'])),
        source: _s(m['source']),
        ref: _s(m['ref']),
      );
}

// ======================================================================= v4
/// Promo otomatis di kasir
/// type:
///  'tebus'   : Tebus murah — belanja minimal [minTotal], barang [productId] boleh dibeli seharga [value] (maks [getQty])
///  'bxgy_same': Beli [buyQty] barang A gratis [getQty] barang A yang sama
///  'bxgy_other': Beli [buyQty] barang A gratis [getQty] barang B ([getProductId])
///  'bxgy_cat' : Beli [buyQty] barang kategori [categoryId] (campur) gratis [getQty] yang termurah
///  'bxgy_pct' : Beli [buyQty] barang A, [getQty] barang berikutnya diskon [value]%
class Promo {
  int? id;
  String name;
  String type;
  bool active;
  String dateFrom; // yyyy-MM-dd (kosong = tanpa batas)
  String dateTo;
  int minTotal;
  int? productId;
  int? getProductId;
  int? categoryId;
  double buyQty;
  double getQty;
  int value;
  String note;
  String productName = '';
  String getProductName = '';
  String categoryName = '';
  Promo({
    this.id,
    required this.name,
    required this.type,
    this.active = true,
    this.dateFrom = '',
    this.dateTo = '',
    this.minTotal = 0,
    this.productId,
    this.getProductId,
    this.categoryId,
    this.buyQty = 1,
    this.getQty = 1,
    this.value = 0,
    this.note = '',
  });

  static const Map<String, String> typeLabels = {
    'tebus': 'Tebus Murah (min. belanja)',
    'bxgy_same': 'Beli X Gratis Y (barang sama)',
    'bxgy_other': 'Beli X Gratis Y (barang lain)',
    'bxgy_cat': 'Beli X Gratis Y (campur 1 kategori, termurah gratis)',
    'bxgy_pct': 'Beli X, Y berikutnya diskon %',
  };
  String get typeLabel => typeLabels[type] ?? type;

  bool runningOn(DateTime d) {
    if (!active) return false;
    final day = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    if (dateFrom.isNotEmpty && day.compareTo(dateFrom) < 0) return false;
    if (dateTo.isNotEmpty && day.compareTo(dateTo) > 0) return false;
    return true;
  }

  factory Promo.fromMap(Map<String, Object?> m) => Promo(
        id: _i(m['id']),
        name: _s(m['name']),
        type: _s(m['type']),
        active: _i(m['active']) == 1,
        dateFrom: _s(m['date_from']),
        dateTo: _s(m['date_to']),
        minTotal: _i(m['min_total']),
        productId: m['product_id'] == null ? null : _i(m['product_id']),
        getProductId: m['get_product_id'] == null ? null : _i(m['get_product_id']),
        categoryId: m['category_id'] == null ? null : _i(m['category_id']),
        buyQty: _d(m['buy_qty']),
        getQty: _d(m['get_qty']),
        value: _i(m['value']),
        note: _s(m['note']),
      )
        ..productName = _s(m['product_name'])
        ..getProductName = _s(m['get_product_name'])
        ..categoryName = _s(m['category_name']);

  Map<String, Object?> toMap() => {
        'name': name.trim(),
        'type': type,
        'active': active ? 1 : 0,
        'date_from': dateFrom,
        'date_to': dateTo,
        'min_total': minTotal,
        'product_id': productId,
        'get_product_id': getProductId,
        'category_id': categoryId,
        'buy_qty': buyQty,
        'get_qty': getQty,
        'value': value,
        'note': note.trim(),
      };
}

class DocLine {
  int? id;
  int productId;
  String name;
  String unit;
  double qty;
  double received; // khusus PO supplier
  int price;
  DocLine({this.id, required this.productId, required this.name, this.unit = 'pcs', this.qty = 1, this.received = 0, this.price = 0});
  int get subtotal => (price * qty).round();
  double get remaining => qty - received < 0 ? 0 : qty - received;
  factory DocLine.fromMap(Map<String, Object?> m) => DocLine(
        id: _i(m['id']),
        productId: _i(m['product_id']),
        name: _s(m['name']),
        unit: _s(m['unit']),
        qty: _d(m['qty']),
        received: _d(m['received']),
        price: _i(m['price']),
      );
}

/// Pre-order pelanggan (pesanan diambil nanti)
class PreOrder {
  int? id;
  String no;
  int? customerId;
  String customer;
  String phone;
  DateTime createdAt;
  String pickupAt; // yyyy-MM-dd HH:mm
  int total;
  int dp;
  String status; // open | siap | selesai | batal
  String note;
  String userName;
  int? saleId;
  List<DocLine> items = [];
  PreOrder({
    this.id,
    this.no = '',
    this.customerId,
    this.customer = '',
    this.phone = '',
    required this.createdAt,
    this.pickupAt = '',
    this.total = 0,
    this.dp = 0,
    this.status = 'open',
    this.note = '',
    this.userName = '',
    this.saleId,
  });
  int get remaining => total - dp < 0 ? 0 : total - dp;
  static const Map<String, String> statusLabels = {'open': 'Dipesan', 'siap': 'Siap diambil', 'selesai': 'Selesai', 'batal': 'Batal'};
  String get statusLabel => statusLabels[status] ?? status;
  factory PreOrder.fromMap(Map<String, Object?> m) => PreOrder(
        id: _i(m['id']),
        no: _s(m['po_no']),
        customerId: m['customer_id'] == null ? null : _i(m['customer_id']),
        customer: _s(m['customer']),
        phone: _s(m['phone']),
        createdAt: parseDb(_s(m['created_at'])),
        pickupAt: _s(m['pickup_at']),
        total: _i(m['total']),
        dp: _i(m['dp']),
        status: _s(m['status']),
        note: _s(m['note']),
        userName: _s(m['user_name']),
        saleId: m['sale_id'] == null ? null : _i(m['sale_id']),
      );
}

/// Purchase Order ke supplier
class SupplierOrder {
  int? id;
  String no;
  int? supplierId;
  String supplierName;
  DateTime createdAt;
  String expectedAt;
  String status; // open | sebagian | diterima | batal
  int total;
  String note;
  String userName;
  List<DocLine> items = [];
  SupplierOrder({
    this.id,
    this.no = '',
    this.supplierId,
    this.supplierName = '',
    required this.createdAt,
    this.expectedAt = '',
    this.status = 'open',
    this.total = 0,
    this.note = '',
    this.userName = '',
  });
  static const Map<String, String> statusLabels = {'open': 'Dipesan', 'sebagian': 'Diterima sebagian', 'diterima': 'Diterima', 'batal': 'Batal'};
  String get statusLabel => statusLabels[status] ?? status;
  factory SupplierOrder.fromMap(Map<String, Object?> m) => SupplierOrder(
        id: _i(m['id']),
        no: _s(m['po_no']),
        supplierId: m['supplier_id'] == null ? null : _i(m['supplier_id']),
        supplierName: _s(m['supplier_name']),
        createdAt: parseDb(_s(m['created_at'])),
        expectedAt: _s(m['expected_at']),
        status: _s(m['status']),
        total: _i(m['total']),
        note: _s(m['note']),
        userName: _s(m['user_name']),
      );
}

/// Ringkasan barang konsinyasi per barang
class ConsignRow {
  final Product product;
  final double received; // total titipan masuk
  final double sold; // terjual (bersih dari retur jual)
  final double returned; // dikembalikan ke penitip
  final double soldUnsettled; // terjual yang belum disetor
  final int dueAmount; // nilai setoran yang belum dibayar
  ConsignRow(this.product, this.received, this.sold, this.returned, this.soldUnsettled, this.dueAmount);
  double get remaining => product.stock;
}

class ConsignSettlement {
  final int id;
  final int supplierId;
  final DateTime createdAt;
  final String periodTo;
  final double soldQty;
  final int amount;
  final String method;
  final String note;
  final String userName;
  ConsignSettlement(this.id, this.supplierId, this.createdAt, this.periodTo, this.soldQty, this.amount, this.method, this.note, this.userName);
  factory ConsignSettlement.fromMap(Map<String, Object?> m) => ConsignSettlement(_i(m['id']), _i(m['supplier_id']), parseDb(_s(m['created_at'])),
      _s(m['period_to']), _d(m['sold_qty']), _i(m['amount']), _s(m['method']), _s(m['note']), _s(m['user_name']));
}

/// Analisis RFM pelanggan
class RfmRow {
  final Customer customer;
  final int recencyDays;
  final int frequency;
  final int monetary;
  final DateTime? lastBuy;
  int r = 0, f = 0, m = 0;
  String segment = '';
  RfmRow(this.customer, this.recencyDays, this.frequency, this.monetary, this.lastBuy);
  String get score => '$r$f$m';
}

/// Riwayat harga beli barang
class PriceHistory {
  final DateTime date;
  final String supplier;
  final String no;
  final double qty;
  final int price;
  PriceHistory(this.date, this.supplier, this.no, this.qty, this.price);
}
