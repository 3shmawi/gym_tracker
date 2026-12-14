// Makes the Access fixtures of the desk importer tests (dashboard/test/fixtures/import/README.md).
// Every name and number is invented. Run: see the README.
import com.healthmarketscience.jackcess.ColumnBuilder;
import com.healthmarketscience.jackcess.DataType;
import com.healthmarketscience.jackcess.Database;
import com.healthmarketscience.jackcess.Database.FileFormat;
import com.healthmarketscience.jackcess.DatabaseBuilder;
import com.healthmarketscience.jackcess.Table;
import com.healthmarketscience.jackcess.TableBuilder;
import java.io.File;
import java.math.BigDecimal;
import java.nio.file.Files;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;

public class MakeFixtures {
  static final String[] FIRST = {"أحمد", "منى", "يوسف", "سارة", "كريم", "هدى", "عمر", "لينا", "طارق", "نور"};
  static final String[] PACKAGES = {"شهري", "ربع سنوي", "١٢ حصة", "برايفت"};
  static final int[] DAYS = {30, 90, 30, 30};
  static final int[] PRICES = {500, 1300, 400, 900};

  public static void main(String[] args) throws Exception {
    File dir = new File(args.length > 0 ? args[0] : ".");
    build(new File(dir, "gym_small.accdb"), FileFormat.V2010);
    build(new File(dir, "gym_small.mdb"), FileFormat.V2000);
    // Jackcess cannot create an encrypted file, so the password fixture is a copy of
    // the first page of gym_small.accdb with the "encrypted" key set in its header (see the README).
    File locked = new File(dir, "gym_password.accdb");
    Files.copy(new File(dir, "gym_small.accdb").toPath(), locked.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
    markEncrypted(locked);
    byte[] junk = new byte[4096];
    new Random(7).nextBytes(junk);
    junk[0] = 'N';
    Files.write(new File(dir, "not_access.accdb").toPath(), junk);
  }

  // Access 2007+ keeps the page-0 header (from byte 0x18, 128 bytes) RC4-encrypted with a fixed key;
  // a non-zero 4-byte "encoding key" at 0x3E inside it marks the file as encrypted.
  static void markEncrypted(File file) throws Exception {
    byte[] data = Files.readAllBytes(file.toPath());
    byte[] key = {(byte) 0xc7, (byte) 0xda, 0x39, 0x6b};
    rc4(key, data, 0x18, 128);
    data[0x3e] = 1;
    data[0x3f] = 2;
    data[0x40] = 3;
    data[0x41] = 4;
    rc4(key, data, 0x18, 128);
    // Only page 0 is kept: the file is refused before any other page is read.
    Files.write(file.toPath(), java.util.Arrays.copyOf(data, 4096));
  }

  static void rc4(byte[] key, byte[] data, int start, int length) {
    int[] s = new int[256];
    for (int i = 0; i < 256; i++) s[i] = i;
    for (int i = 0, j = 0; i < 256; i++) {
      j = (j + s[i] + (key[i % key.length] & 0xff)) & 0xff;
      int t = s[i]; s[i] = s[j]; s[j] = t;
    }
    int i = 0, j = 0;
    for (int k = 0; k < length; k++) {
      i = (i + 1) & 0xff;
      j = (j + s[i]) & 0xff;
      int t = s[i]; s[i] = s[j]; s[j] = t;
      data[start + k] ^= (byte) s[(s[i] + s[j]) & 0xff];
    }
  }

  static void build(File file, FileFormat format) throws Exception {
    file.delete();
    try (Database db = new DatabaseBuilder(file).setFileFormat(format).create()) {
      Table members = new TableBuilder("الأعضاء")
          .addColumn(new ColumnBuilder("رقم", DataType.LONG))
          .addColumn(new ColumnBuilder("الاسم", DataType.TEXT))
          .addColumn(new ColumnBuilder("الموبايل", DataType.TEXT))
          .addColumn(new ColumnBuilder("باركود", DataType.TEXT))
          .addColumn(new ColumnBuilder("النوع", DataType.TEXT))
          .addColumn(new ColumnBuilder("ملاحظات", DataType.MEMO))
          .toTable(db);
      Table subs = new TableBuilder("الاشتراكات")
          .addColumn(new ColumnBuilder("رقم", DataType.LONG))
          .addColumn(new ColumnBuilder("رقم العضو", DataType.LONG))
          .addColumn(new ColumnBuilder("الباقة", DataType.TEXT))
          .addColumn(new ColumnBuilder("من", DataType.SHORT_DATE_TIME))
          .addColumn(new ColumnBuilder("إلى", DataType.SHORT_DATE_TIME))
          .addColumn(new ColumnBuilder("السعر", DataType.MONEY))
          .addColumn(new ColumnBuilder("باقي", DataType.MONEY))
          .toTable(db);
      Table pays = new TableBuilder("المدفوعات")
          .addColumn(new ColumnBuilder("رقم العضو", DataType.LONG))
          .addColumn(new ColumnBuilder("المبلغ", DataType.MONEY))
          .addColumn(new ColumnBuilder("التاريخ", DataType.SHORT_DATE_TIME))
          .toTable(db);

      Random rnd = new Random(42);
      for (int m = 1; m <= 30; m++) {
        String name = FIRST[m % FIRST.length] + " تجريبي " + m;
        // Members 5 and 6 have no phone; member 8 reuses member 7's card number.
        String phone = (m == 5 || m == 6) ? null : String.format("0100000%04d", m);
        String barcode = m == 8 ? "700007" : String.valueOf(700000 + m);
        members.addRow(m, name, phone, barcode, m % 3 == 0 ? "أنثى" : "ذكر", m == 2 ? "عضو مؤسس" : null);
      }
      int subId = 0;
      List<Object[]> payRows = new ArrayList<>();
      for (int m = 1; m <= 30; m++) {
        int count = m <= 28 ? 2 : 1; // 58 subscriptions
        for (int k = 0; k < count; k++) {
          subId++;
          int p = (m + k) % PACKAGES.length;
          LocalDate start = LocalDate.of(2026, 1, 5).plusDays(k * 120L + m * 3L);
          LocalDate end = start.plusDays(DAYS[p] - 1);
          BigDecimal price = BigDecimal.valueOf(PRICES[p]);
          // Every third subscription still owes 200; the rest are paid in full, in 1 or 2 payments.
          BigDecimal owes = subId % 3 == 0 ? BigDecimal.valueOf(200) : BigDecimal.ZERO;
          BigDecimal paid = price.subtract(owes);
          String pkg = (subId == 4 || subId == 17) ? null : PACKAGES[p]; // two with no package
          subs.addRow(subId, m, pkg, LocalDateTime.of(start, java.time.LocalTime.NOON), LocalDateTime.of(end, java.time.LocalTime.NOON), price, owes);
          if (subId % 2 == 0 && paid.compareTo(BigDecimal.valueOf(100)) > 0) {
            BigDecimal first = BigDecimal.valueOf(100);
            payRows.add(new Object[] {m, first, LocalDateTime.of(start, java.time.LocalTime.NOON)});
            payRows.add(new Object[] {m, paid.subtract(first), LocalDateTime.of(start.plusDays(3), java.time.LocalTime.NOON)});
          } else if (paid.signum() > 0) {
            payRows.add(new Object[] {m, paid, LocalDateTime.of(start, java.time.LocalTime.NOON)});
          }
        }
      }
      for (Object[] row : payRows) pays.addRow(row);
      System.out.println(file.getName() + ": members=30 subscriptions=" + subId + " payments=" + payRows.size());
    }
  }
}
