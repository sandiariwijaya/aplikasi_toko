part of 'database.dart';

/// Fitur versi 4: multi-satuan, varian, harga bertingkat, promo, pre-order,
/// purchase order supplier, konsinyasi, RFM & riwayat.
class Repo4 {
  static Future<Database> get _db => Db.instance;

  static Future<String> _no(DatabaseExecutor ex, String table, String prefix) async {
    final now = DateTime.now();
    final day = '${now.year % 100}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    var seq = (Sqflite.firstIntValue(await ex.rawQuery('SELECT COUNT(*) FROM $table WHERE created_at LIKE ?', ['${dbDay(now)}%'])) ?? 0) + 1;
    while (true) {
      final no = '$prefix$day-${seq.toString().padLeft(3, '0')}';
      final e = await ex.query(table, columns: ['id'], where: 'po_no=?', whereArgs: [no]);
      if (e.isEmpty) return no;
      seq++;
    }
  }

  // ============================ SATUAN & HARGA BERTINGKAT ============================
  static Future<List<ProductUnit>> units(int productId) async {
    final r = await (await _db).query('product_units', where: 'product_id=?', whereArgs: [productId], orderBy: 'factor');
    return r.map(ProductUnit.fromMap).toList();
  }

  static Future<void> saveUnits(int productId, List<ProductUnit> list) async {
    final db = await _db;
    await db.transaction((tx) async {
      await tx.delete('product_units', where: 'product_id=?', whereArgs: [productId]);
      for (final u in list) {
        if (u.name.trim().isEmpty || u.factor <= 0) continue;
        u.productId = productId;
        await tx.insert('product_units', u.toMap());
      }
    });
  }

  static Future<List<PriceTier>> tiers(int productId) async {
    final r = await (await _db).query('price_tiers', where: 'product_id=?', whereArgs: [productId], orderBy: 'min_qty');
    return r.map(PriceTier.fromMap).toList();
  }

  static Future<void> saveTiers(int productId, List<PriceTier> list) async {
    final db = await _db;
    await db.transaction((tx) async {
      await tx.delete('price_tiers', where: 'product_id=?', whereArgs: [productId]);
      for (final t in list) {
        if (t.minQty <= 0 || t.price <= 0) continue;
        await tx.insert('price_tiers', {'product_id': productId, 'min_qty': t.minQty, 'price': t.price});
      }
    });
  }

  /// Isi daftar satuan & harga bertingkat untuk banyak barang sekaligus (dipakai di kasir)
  static Future<void> loadExtras(List<Product> list) async {
    final db = await _db;
    final u = await db.query('product_units', orderBy: 'factor');
    final t = await db.query('price_tiers', orderBy: 'min_qty');
    final um = <int, List<ProductUnit>>{};
    for (final m in u) {
      final x = ProductUnit.fromMap(m);
      um.putIfAbsent(x.productId, () => []).add(x);
    }
    final tm = <int, List<PriceTier>>{};
    for (final m in t) {
      final x = PriceTier.fromMap(m);
      tm.putIfAbsent(x.productId, () => []).add(x);
    }
    for (final p in list) {
      p.units = um[p.id] ?? [];
      p.tiers = tm[p.id] ?? [];
    }
  }

  /// Cari satuan berdasarkan barcode kemasan (mis. barcode karton)
  static Future<(Product, ProductUnit)?> unitByBarcode(String code) async {
    final db = await _db;
    final r = await db.query('product_units', where: 'barcode=?', whereArgs: [code.trim()], limit: 1);
    if (r.isEmpty) return null;
    final u = ProductUnit.fromMap(r.first);
    final p = await Repo.productById(u.productId);
    if (p == null) return null;
    return (p, u);
  }

  static Future<bool> unitBarcodeUsed(String code, int exceptProductId) async {
    if (code.trim().isEmpty) return false;
    final db = await _db;
    final a = await db.query('product_units', columns: ['id'], where: 'barcode=? AND product_id<>?', whereArgs: [code.trim(), exceptProductId]);
    if (a.isNotEmpty) return true;
    final b = await db.query('products', columns: ['id'], where: 'barcode=? AND id<>?', whereArgs: [code.trim(), exceptProductId]);
    return b.isNotEmpty;
  }

  // ============================ VARIAN ============================
  static Future<List<Product>> variants(int parentId) async {
    final db = await _db;
    final r = await db.rawQuery('${Repo._prodSel} WHERE p.parent_id=? ORDER BY p.variant COLLATE NOCASE', [parentId]);
    return r.map(Product.fromMap).toList();
  }

  static Future<int> variantCount(int parentId) async {
    final db = await _db;
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM products WHERE parent_id=?', [parentId])) ?? 0;
  }

  // ============================ RIWAYAT ============================
  static Future<List<PriceHistory>> priceHistory(int productId, {int limit = 100}) async {
    final db = await _db;
    final r = await db.rawQuery(
        'SELECT p.created_at, p.supplier_name, p.invoice_no, i.qty, i.buy_price FROM purchase_items i JOIN purchases p ON p.id=i.purchase_id '
        'WHERE i.product_id=? AND p.status=0 ORDER BY p.created_at DESC LIMIT ?',
        [productId, limit]);
    return r
        .map((m) => PriceHistory(parseDb(m['created_at']?.toString()), (m['supplier_name'] ?? '').toString(), (m['invoice_no'] ?? '').toString(),
            (m['qty'] as num?)?.toDouble() ?? 0, (m['buy_price'] as num?)?.toInt() ?? 0))
        .toList();
  }

  static Future<List<Sale>> customerSales(int customerId, {int limit = 300}) async {
    final db = await _db;
    final r = await db.query('sales', where: 'customer_id=? AND status=0', whereArgs: [customerId], orderBy: 'id DESC', limit: limit);
    return r.map(Sale.fromMap).toList();
  }

  /// Barang yang paling sering dibeli pelanggan
  static Future<List<(String, double, int)>> customerTopItems(int customerId, {int limit = 10}) async {
    final db = await _db;
    final r = await db.rawQuery(
        'SELECT i.name, SUM(i.qty * IFNULL(i.factor,1)) q, SUM(i.subtotal) t FROM sale_items i JOIN sales s ON s.id=i.sale_id '
        'WHERE s.customer_id=? AND s.status=0 GROUP BY i.product_id ORDER BY t DESC LIMIT ?',
        [customerId, limit]);
    return r.map((m) => ((m['name'] ?? '').toString(), (m['q'] as num?)?.toDouble() ?? 0, (m['t'] as num?)?.toInt() ?? 0)).toList();
  }

  // ============================ RFM ============================
  /// Skor 1-5 berdasarkan peringkat (kuintil) dan segmen pelanggan
  static Future<List<RfmRow>> rfm({int days = 365}) async {
    final db = await _db;
    final from = dbDay(DateTime.now().subtract(Duration(days: days)));
    final r = await db.rawQuery(
        'SELECT c.*, MAX(s.created_at) last_buy, COUNT(s.id) freq, SUM(s.total) money FROM customers c '
        'JOIN sales s ON s.customer_id=c.id AND s.status=0 AND s.created_at>=? GROUP BY c.id',
        ['$from 00:00:00']);
    final now = DateTime.now();
    final rows = <RfmRow>[];
    for (final m in r) {
      final last = m['last_buy'] == null ? null : DateTime.tryParse(m['last_buy'].toString());
      final rec = last == null ? days : DateTime(now.year, now.month, now.day).difference(DateTime(last.year, last.month, last.day)).inDays;
      rows.add(RfmRow(Customer.fromMap(m), rec, (m['freq'] as num?)?.toInt() ?? 0, (m['money'] as num?)?.toInt() ?? 0, last));
    }
    if (rows.isEmpty) return rows;
    int score(List<num> sorted, num v, {bool reverse = false}) {
      // posisi kuintil: 1 (terendah) .. 5 (tertinggi)
      var idx = 0;
      while (idx < sorted.length && sorted[idx] < v) {
        idx++;
      }
      final pct = sorted.length <= 1 ? 1.0 : idx / (sorted.length - 1);
      var s = (pct * 5).ceil().clamp(1, 5).toInt();
      if (reverse) s = 6 - s;
      return s;
    }

    final rs = rows.map((e) => e.recencyDays).toList()..sort();
    final fs = rows.map((e) => e.frequency).toList()..sort();
    final ms = rows.map((e) => e.monetary).toList()..sort();
    for (final x in rows) {
      x.r = score(rs, x.recencyDays, reverse: true); // makin baru makin tinggi
      x.f = score(fs, x.frequency);
      x.m = score(ms, x.monetary);
      x.segment = segmentOf(x.r, x.f, x.m);
    }
    rows.sort((a, b) => (b.r + b.f + b.m).compareTo(a.r + a.f + a.m));
    return rows;
  }

  static const List<String> segments = [
    'Champion',
    'Loyal',
    'Potensial Loyal',
    'Pelanggan Baru',
    'Menjanjikan',
    'Perlu Perhatian',
    'Hampir Hilang',
    'At-Risk',
    'Jangan Sampai Hilang',
    'Hibernasi',
    'Hilang',
  ];

  static String segmentOf(int r, int f, int m) {
    final fm = ((f + m) / 2).round();
    if (r >= 4 && fm >= 4) return 'Champion';
    if (r >= 3 && fm >= 4) return 'Loyal';
    if (r >= 4 && fm >= 2) return 'Potensial Loyal';
    if (r >= 4 && fm <= 1) return 'Pelanggan Baru';
    if (r == 3 && fm <= 1) return 'Menjanjikan';
    if (r == 3 && fm >= 2) return 'Perlu Perhatian';
    if (r == 2 && fm <= 2) return 'Hampir Hilang';
    if (r <= 2 && fm >= 4) return r == 1 ? 'Jangan Sampai Hilang' : 'At-Risk';
    if (r == 2) return 'At-Risk';
    if (fm >= 2) return 'Hibernasi';
    return 'Hilang';
  }

  static const Map<String, String> segmentTips = {
    'Champion': 'Belanja baru-baru ini, sering, dan besar. Beri apresiasi / hadiah, jadikan duta toko.',
    'Loyal': 'Sering belanja dengan nilai besar. Tawarkan program loyalitas & barang baru.',
    'Potensial Loyal': 'Baru belanja dan cukup sering. Dorong dengan promo paket / member.',
    'Pelanggan Baru': 'Baru pertama/kedua kali belanja. Sambut dengan ramah, beri promo kunjungan berikutnya.',
    'Menjanjikan': 'Belanja belum lama, tapi jarang & kecil. Kenalkan produk lain.',
    'Perlu Perhatian': 'Lumayan aktif tapi mulai jarang. Kirim info promo terbatas.',
    'Hampir Hilang': 'Lama tidak belanja dan nilainya kecil. Hubungi dengan penawaran menarik.',
    'At-Risk': 'Dulu sering/besar, sekarang lama tidak datang. Segera hubungi & beri penawaran khusus.',
    'Jangan Sampai Hilang': 'Pelanggan besar yang sudah lama tidak datang. Prioritas untuk dihubungi.',
    'Hibernasi': 'Sudah lama tidak belanja. Coba promo besar untuk mengajak kembali.',
    'Hilang': 'Paling lama tidak belanja dan nilai kecil. Tidak perlu biaya promo besar.',
  };

  // ============================ PROMO ============================
  static const String _promoSel = 'SELECT pr.*, IFNULL(a.name, \'\') product_name, IFNULL(b.name, \'\') get_product_name, '
      'IFNULL(c.name, \'\') category_name FROM promos pr LEFT JOIN products a ON a.id=pr.product_id '
      'LEFT JOIN products b ON b.id=pr.get_product_id LEFT JOIN categories c ON c.id=pr.category_id';

  static Future<List<Promo>> promos({bool onlyActive = false}) async {
    final db = await _db;
    final r = await db.rawQuery('$_promoSel${onlyActive ? ' WHERE pr.active=1' : ''} ORDER BY pr.active DESC, pr.id DESC');
    return r.map(Promo.fromMap).toList();
  }

  static Future<int> savePromo(Promo p) async {
    final db = await _db;
    if (p.id == null) return db.insert('promos', p.toMap());
    await db.update('promos', p.toMap(), where: 'id=?', whereArgs: [p.id]);
    return p.id!;
  }

  static Future<void> deletePromo(int id) async => (await _db).delete('promos', where: 'id=?', whereArgs: [id]);

  // ============================ PRE-ORDER ============================
  static Future<List<PreOrder>> preorders({String status = '', String q = ''}) async {
    final db = await _db;
    final where = <String>[];
    final args = <Object?>[];
    if (status == 'aktif') {
      where.add("status IN ('open','siap')");
    } else if (status.isNotEmpty) {
      where.add('status=?');
      args.add(status);
    }
    if (q.trim().isNotEmpty) {
      where.add('(po_no LIKE ? OR customer LIKE ? OR phone LIKE ?)');
      final t = '%${q.trim()}%';
      args.addAll([t, t, t]);
    }
    final r = await db.query('preorders',
        where: where.isEmpty ? null : where.join(' AND '), whereArgs: args, orderBy: "CASE WHEN status IN ('open','siap') THEN 0 ELSE 1 END, pickup_at, id DESC");
    return r.map(PreOrder.fromMap).toList();
  }

  static Future<PreOrder?> preorderById(int id) async {
    final db = await _db;
    final r = await db.query('preorders', where: 'id=?', whereArgs: [id]);
    if (r.isEmpty) return null;
    final p = PreOrder.fromMap(r.first);
    p.items = (await db.query('preorder_items', where: 'preorder_id=?', whereArgs: [id], orderBy: 'id')).map(DocLine.fromMap).toList();
    return p;
  }

  static Future<PreOrder> savePreOrder(PreOrder p) async {
    final db = await _db;
    return db.transaction((tx) async {
      p.total = p.items.fold<int>(0, (a, l) => a + l.subtotal);
      final map = {
        'customer_id': p.customerId,
        'customer': p.customer.trim(),
        'phone': p.phone.trim(),
        'pickup_at': p.pickupAt,
        'total': p.total,
        'dp': p.dp,
        'status': p.status,
        'note': p.note.trim(),
        'user_name': p.userName,
      };
      if (p.id == null) {
        p.no = await _no(tx, 'preorders', 'PO');
        p.createdAt = DateTime.now();
        p.id = await tx.insert('preorders', {...map, 'po_no': p.no, 'created_at': dbDateTime(p.createdAt)});
      } else {
        await tx.update('preorders', map, where: 'id=?', whereArgs: [p.id]);
        await tx.delete('preorder_items', where: 'preorder_id=?', whereArgs: [p.id]);
      }
      for (final l in p.items) {
        await tx.insert('preorder_items',
            {'preorder_id': p.id, 'product_id': l.productId, 'name': l.name, 'unit': l.unit, 'qty': l.qty, 'price': l.price});
      }
      return p;
    });
  }

  static Future<void> setPreOrderStatus(int id, String status) async =>
      (await _db).update('preorders', {'status': status}, where: 'id=?', whereArgs: [id]);

  static Future<void> addPreOrderDp(int id, int amount) async =>
      (await _db).rawUpdate('UPDATE preorders SET dp=dp+? WHERE id=?', [amount, id]);

  /// Pesanan diambil: dibuat transaksi penjualan (stok berkurang), DP dihitung sebagai bayar sebagian
  static Future<Sale> completePreOrder(PreOrder p, {required int payNow, required String method, required String user, String prefix = 'TK'}) async {
    final lines = <CartLine>[];
    for (final l in p.items) {
      final pr = await Repo.productById(l.productId);
      if (pr == null) continue;
      lines.add(CartLine(pr, qty: l.qty, price: l.price, manualPrice: true));
    }
    final paidTotal = p.dp + payNow;
    final lunas = paidTotal >= p.total;
    final sale = await Repo.createSale(
      lines: lines,
      discount: 0,
      paid: payNow,
      method: method,
      user: user,
      customer: p.customer,
      customerId: p.customerId,
      note: 'Pre-order ${p.no}${p.dp > 0 ? ' • DP ${rp(p.dp)} sudah diterima' : ''}',
      prefix: prefix,
      payStatus: lunas ? 'lunas' : (paidTotal > 0 ? 'sebagian' : 'piutang'),
      paidAmount: lunas ? null : paidTotal,
    );
    final db = await _db;
    await db.update('preorders', {'status': 'selesai', 'sale_id': sale.id, 'dp': lunas ? p.total : paidTotal}, where: 'id=?', whereArgs: [p.id]);
    return sale;
  }

  // ============================ PURCHASE ORDER SUPPLIER ============================
  static Future<List<SupplierOrder>> supplierOrders({String status = '', String q = ''}) async {
    final db = await _db;
    final where = <String>[];
    final args = <Object?>[];
    if (status == 'aktif') {
      where.add("status IN ('open','sebagian')");
    } else if (status.isNotEmpty) {
      where.add('status=?');
      args.add(status);
    }
    if (q.trim().isNotEmpty) {
      where.add('(po_no LIKE ? OR supplier_name LIKE ?)');
      final t = '%${q.trim()}%';
      args.addAll([t, t]);
    }
    final r = await db.query('supplier_orders', where: where.isEmpty ? null : where.join(' AND '), whereArgs: args, orderBy: 'id DESC');
    return r.map(SupplierOrder.fromMap).toList();
  }

  static Future<SupplierOrder?> supplierOrderById(int id) async {
    final db = await _db;
    final r = await db.query('supplier_orders', where: 'id=?', whereArgs: [id]);
    if (r.isEmpty) return null;
    final o = SupplierOrder.fromMap(r.first);
    o.items = (await db.query('supplier_order_items', where: 'order_id=?', whereArgs: [id], orderBy: 'id')).map(DocLine.fromMap).toList();
    return o;
  }

  static Future<SupplierOrder> saveSupplierOrder(SupplierOrder o) async {
    final db = await _db;
    return db.transaction((tx) async {
      o.total = o.items.fold<int>(0, (a, l) => a + l.subtotal);
      final map = {
        'supplier_id': o.supplierId,
        'supplier_name': o.supplierName,
        'expected_at': o.expectedAt,
        'status': o.status,
        'total': o.total,
        'note': o.note.trim(),
        'user_name': o.userName,
      };
      if (o.id == null) {
        o.no = await _no(tx, 'supplier_orders', 'PS');
        o.createdAt = DateTime.now();
        o.id = await tx.insert('supplier_orders', {...map, 'po_no': o.no, 'created_at': dbDateTime(o.createdAt)});
      } else {
        await tx.update('supplier_orders', map, where: 'id=?', whereArgs: [o.id]);
        await tx.delete('supplier_order_items', where: 'order_id=?', whereArgs: [o.id]);
      }
      for (final l in o.items) {
        await tx.insert('supplier_order_items', {
          'order_id': o.id,
          'product_id': l.productId,
          'name': l.name,
          'unit': l.unit,
          'qty': l.qty,
          'received': l.received,
          'price': l.price,
        });
      }
      return o;
    });
  }

  static Future<void> setSupplierOrderStatus(int id, String status) async =>
      (await _db).update('supplier_orders', {'status': status}, where: 'id=?', whereArgs: [id]);

  /// Terima barang dari PO: dibuat nota pembelian (stok bertambah) untuk jumlah yang diterima
  static Future<Purchase?> receiveSupplierOrder(SupplierOrder o, Map<int, (double, int, String)> recv,
      {required String user, Supplier? supplier, String refNo = '', String payStatus = 'lunas', int? paidAmount, String dueDate = ''}) async {
    final lines = <CartLine>[];
    for (final l in o.items) {
      final r = recv[l.id];
      if (r == null || r.$1 <= 0) continue;
      final pr = await Repo.productById(l.productId);
      if (pr == null) continue;
      lines.add(CartLine(pr, qty: r.$1, price: r.$2, expiry: r.$3));
    }
    if (lines.isEmpty) return null;
    final pb = await Repo.createPurchase(
      lines: lines,
      user: user,
      supplier: supplier,
      refNo: refNo,
      note: 'Terima barang dari PO ${o.no}',
      payStatus: payStatus,
      paidAmount: paidAmount,
      dueDate: dueDate,
    );
    final db = await _db;
    await db.transaction((tx) async {
      for (final l in o.items) {
        final r = recv[l.id];
        if (r == null || r.$1 <= 0) continue;
        l.received += r.$1;
        await tx.update('supplier_order_items', {'received': l.received}, where: 'id=?', whereArgs: [l.id]);
      }
      final done = o.items.every((l) => l.received >= l.qty);
      await tx.update('supplier_orders', {'status': done ? 'diterima' : 'sebagian'}, where: 'id=?', whereArgs: [o.id]);
    });
    return pb;
  }

  // ============================ KONSINYASI ============================
  /// Supplier penitip beserta jumlah barang konsinyasi
  static Future<List<(Supplier, int)>> consignors() async {
    final db = await _db;
    final r = await db.rawQuery(
        'SELECT s.*, (SELECT COUNT(*) FROM products p WHERE p.consign_id=s.id) n FROM suppliers s '
        'WHERE s.id IN (SELECT DISTINCT consign_id FROM products WHERE consign_id>0) ORDER BY s.name COLLATE NOCASE');
    return r.map((m) => (Supplier.fromMap(m), (m['n'] as num?)?.toInt() ?? 0)).toList();
  }

  static Future<String> lastSettlement(int supplierId) async {
    final db = await _db;
    final r = await db.rawQuery('SELECT MAX(period_to) t FROM consign_settlements WHERE supplier_id=?', [supplierId]);
    return (r.first['t'] ?? '').toString();
  }

  static Future<List<ConsignRow>> consignRows(int supplierId) async {
    final db = await _db;
    final prods = (await db.rawQuery('${Repo._prodSel} WHERE p.consign_id=? ORDER BY p.name COLLATE NOCASE', [supplierId])).map(Product.fromMap).toList();
    final since = await lastSettlement(supplierId);
    final out = <ConsignRow>[];
    for (final p in prods) {
      final inn = await db.rawQuery("SELECT IFNULL(SUM(qty),0) q FROM consign_moves WHERE product_id=? AND type='masuk'", [p.id]);
      final ret = await db.rawQuery("SELECT IFNULL(SUM(qty),0) q FROM consign_moves WHERE product_id=? AND type='retur'", [p.id]);
      final sold = await db.rawQuery(
          'SELECT IFNULL(SUM(i.qty*IFNULL(i.factor,1)),0) q FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.status=0 AND i.product_id=?',
          [p.id]);
      final rj = await db.rawQuery(
          "SELECT IFNULL(SUM(i.qty),0) q FROM return_items i JOIN returns r ON r.id=i.return_id WHERE r.status=0 AND r.type='jual' AND i.cond='bagus' AND i.product_id=?",
          [p.id]);
      final unsettled = await db.rawQuery(
          'SELECT IFNULL(SUM(i.qty*IFNULL(i.factor,1)),0) q FROM sale_items i JOIN sales s ON s.id=i.sale_id '
          'WHERE s.status=0 AND i.product_id=? AND s.created_at>?',
          [p.id, since.isEmpty ? '0000' : since]);
      double n(List<Map<String, Object?>> r) => (r.first['q'] as num?)?.toDouble() ?? 0;
      final soldNet = n(sold) - n(rj);
      final un = n(unsettled);
      out.add(ConsignRow(p, n(inn), soldNet < 0 ? 0 : soldNet, n(ret), un, (un * p.buyPrice).round()));
    }
    return out;
  }

  /// Terima titipan barang (stok bertambah)
  static Future<void> consignIn(Product p, double qty, int cost, {required String user, String note = ''}) async {
    final db = await _db;
    await db.transaction((tx) async {
      await tx.rawUpdate('UPDATE products SET stock=stock+?, buy_price=? WHERE id=?', [qty, cost, p.id]);
      final r = await tx.query('products', columns: ['stock'], where: 'id=?', whereArgs: [p.id]);
      final after = (r.first['stock'] as num?)?.toDouble() ?? 0;
      await tx.insert('consign_moves', {
        'product_id': p.id,
        'supplier_id': p.consignId,
        'type': 'masuk',
        'qty': qty,
        'cost': cost,
        'created_at': dbDateTime(DateTime.now()),
        'note': note,
        'user_name': user,
      });
      await Repo._move(tx, p.id!, p.name, 'titip-masuk', qty, after, 'KONSINYASI', user, note);
    });
  }

  /// Kembalikan barang titipan ke penitip (stok berkurang otomatis)
  static Future<void> consignReturn(Product p, double qty, {required String user, String note = ''}) async {
    final db = await _db;
    await db.transaction((tx) async {
      await tx.rawUpdate('UPDATE products SET stock=stock-? WHERE id=?', [qty, p.id]);
      final r = await tx.query('products', columns: ['stock'], where: 'id=?', whereArgs: [p.id]);
      final after = (r.first['stock'] as num?)?.toDouble() ?? 0;
      await tx.insert('consign_moves', {
        'product_id': p.id,
        'supplier_id': p.consignId,
        'type': 'retur',
        'qty': qty,
        'cost': p.buyPrice,
        'created_at': dbDateTime(DateTime.now()),
        'note': note,
        'user_name': user,
      });
      await Repo._move(tx, p.id!, p.name, 'titip-retur', -qty, after, 'KONSINYASI', user, note);
    });
  }

  /// Setor hasil penjualan barang titipan ke penitip
  static Future<void> consignSettle(int supplierId, {required double soldQty, required int amount, required String method, String note = '', required String user}) async {
    final db = await _db;
    final now = dbDateTime(DateTime.now());
    await db.insert('consign_settlements', {
      'supplier_id': supplierId,
      'created_at': now,
      'period_to': now,
      'sold_qty': soldQty,
      'amount': amount,
      'method': method,
      'note': note,
      'user_name': user,
    });
  }

  static Future<List<ConsignSettlement>> settlements(int supplierId) async {
    final db = await _db;
    final r = await db.query('consign_settlements', where: 'supplier_id=?', whereArgs: [supplierId], orderBy: 'id DESC');
    return r.map(ConsignSettlement.fromMap).toList();
  }

  static Future<List<Map<String, Object?>>> consignMoves(int supplierId) async {
    final db = await _db;
    return db.rawQuery(
        'SELECT m.*, p.name FROM consign_moves m LEFT JOIN products p ON p.id=m.product_id WHERE m.supplier_id=? ORDER BY m.id DESC LIMIT 300',
        [supplierId]);
  }
}
