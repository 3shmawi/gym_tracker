# Import fixtures (fake data)

Access files used by the importer tests. Every name, phone and number in them
is invented ("... تجريبي N", phones 0100000xxxx); none is real.

| File | What it is |
|---|---|
| `gym_small.accdb` | Access 2010 file: `الأعضاء` (30 members), `الاشتراكات` (58 subscriptions), `المدفوعات` (87 payments). Has members with no phone, a repeated barcode, and subscriptions with no package. |
| `gym_small.mdb` | The same data as Access 2000 (`.mdb`). |
| `gym_password.accdb` | Only the first 4 KB of an `.accdb` with the "encrypted" flag set in the header. Jackcess cannot create encrypted files, so this is a header-flagged stand-in: enough for the reader's password check, not a readable database. |
| `not_access.accdb` | 4 KB of random bytes that start with `N`: not an Access file. |

`gym_small.accdb` is about 390 KB: an empty Access 2007+ file written by
Jackcess is already about 327 KB, so it cannot be smaller.

## Regenerating

`MakeFixtures.java` writes all four files into the folder you give it. It
needs Jackcess 5.0.4 and its dependencies (commons-lang3, commons-logging) and
jackcess-encrypt 5.0.0, all from Maven Central, on the class path:

```bash
javac -cp "lib/*" MakeFixtures.java
java -cp "lib/*:." MakeFixtures test/fixtures/import
```

The generated files are committed, so the tests do not need Java.
