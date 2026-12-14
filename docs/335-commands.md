# 335 • คู่มือคำสั่งสำหรับผู้ติดตั้ง

**ร่างเตรียมการ 14 ธันวาคม 2569 ยังไม่อนุมัติให้เริ่ม** ไม่ได้เชื่อมต่อ Production คำสั่งในส่วนที่ 2 เป็นต้นไปต้องมีสิทธิ์เฉพาะเป้าหมายและช่วงเวลาที่เจ้าของอนุมัติแยกต่างหาก ห้ามเปลี่ยน main ห้ามเพิ่มค่าใช้จ่าย ห้ามทำรายการเงินจริง ห้ามใช้ชุดตัวอย่างติดตั้ง

## 1. ตรวจชุดแบบออฟไลน์

ใช้ checkout สะอาดของ test-order-system ที่ commit ระบุในใบอนุมัติ ใช้ Node 24, Python 3.10 ขึ้นไปและแพ็กเกจจาก lockfile ใช้ Bash กับไดเรกทอรีส่วนตัวที่สร้างใหม่ แยกจากโครงการ สคริปต์จัดชุดไม่อัปโหลดสิ่งใด

```bash
set -euo pipefail
umask 077
test "$(git branch --show-current)" = test-order-system
git rev-parse HEAD
work=$(mktemp -d)
npm ci --no-audit --no-fund
python3 -B tests/qr_release_subset.py
python3 release/335/prepare.py --out "$work/reference.zip"
node release/335/stage.mjs "$work/simulation" --simulate
node tests/check_staged_origins.mjs "$work/simulation"
(cd "$work/simulation" && sha256sum -c SHA256SUMS)
```

ตรวจผล [ซ้อม Migration และกู้คืน](../release/335/README.md) และ [รายการรับเครื่อง](334.md) ก่อนอนุมัติ ข้อมูลจำลองใช้โดเมน .invalid เท่านั้น ตัวตรวจ OPTIONS จำลอง 5 ฟังก์ชัน × 4 ต้นทาง ทดสอบเฉพาะการอนุญาตต้นทาง ไม่ได้ตรวจการรับส่งกับบริการจริง

## 2. หลังอนุมัติเท่านั้น • ระบุเป้าหมายและสำรอง

ระบุผู้ปฏิบัติงาน ผู้สั่งย้อน รุ่นก่อนและหลัง กำหนดช่วงหยุดเขียนและเวลาสูงสุดที่ยอมรับได้ หยุดถ้ามีการเปิดกะหรือรายการค้างที่ยังไม่กระทบยอด เก็บข้อมูลในพื้นที่เข้ารหัสที่มีอยู่ ตรวจสิทธิ์และพื้นที่ว่างก่อนทำงาน ตรวจว่าเครื่องมี Supabase CLI รุ่นที่รองรับ --remote, Docker และ psql ที่เข้ากันได้กับฐานปลายทาง ใช้โปรไฟล์ libpq แยกสองชื่อ ตรวจปลายทางจริงด้วยผู้ตรวจอีกคน ห้ามใส่รหัสผ่านในคำสั่ง ไฟล์ติดตามงาน หรือ Git

- REVIEWED_COMMIT คือรหัส SHA เต็มที่อนุมัติ PROJECT_REF คือโครงการที่อนุมัติ REVIEWED_ORIGIN คือ HTTPS origin ของเว็บจริงโดยไม่มี / ท้าย
- REVIEWED_API คือ URL โครงการที่ตรวจแล้ว REVIEWED_PUBLIC_KEY รับเฉพาะ publishable key ของเว็บ ห้ามใช้ service role หรือ secret key ห้ามนำตัวแปรไปใส่ใน Git
- SOURCE_SERVICE และ RESTORE_SERVICE เป็นชื่อโปรไฟล์ฐานต้นทางและฐานซ้อมว่างที่แยกจากกัน ต้องยืนยันว่าไม่ได้ชี้ฐานเดียวกันแม้ชื่อจะต่างกัน BACKUP_PARENT คือที่เก็บเข้ารหัสส่วนตัว นอก repo ให้ปิด shell tracing
- เก็บหลักฐานเวอร์ชัน Edge โค้ดเดิม การตั้งค่า JWT, permissions, Auth redirect, RLS, ค่า environment และชื่อ secrets แยกในระบบที่ควบคุมสิทธิ์ เก็บ Cloudflare deployment ID เดิม ตรวจว่ามีทางนำรุ่นเดิมกลับ เปิดอ่าน secrets ที่จำเป็นได้จากแหล่งจัดเก็บเดิม ห้ามดึงจาก log

```bash
test "$(git rev-parse HEAD)" = "${REVIEWED_COMMIT:?}"
test "${PROJECT_REF:?}" != wtmzmlwoislumwxrffuj
test "${REVIEWED_API:?}" = "https://$PROJECT_REF.supabase.co"
test "${SOURCE_SERVICE:?}" != "${RESTORE_SERVICE:?}"
supabase --version
supabase db dump --help
supabase functions deploy --help
psql --version
backup=$(mktemp -d "${BACKUP_PARENT:?}/shop-XXXXXXXX")
psql -X "service=$SOURCE_SERVICE" -v ON_ERROR_STOP=1 --csv -f release/335/ledger.sql > "$backup/ledger.csv"
psql -X "service=$SOURCE_SERVICE" -v ON_ERROR_STOP=1 --csv -f release/335/catalog.sql > "$backup/catalog.csv"
supabase db dump --remote="$PROJECT_REF" --role-only -f "$backup/roles.sql"
supabase db dump --remote="$PROJECT_REF" -f "$backup/schema.sql"
supabase db dump --remote="$PROJECT_REF" --data-only --use-copy -x "storage.buckets_vectors" -x "storage.vector_indexes" -f "$backup/data.sql"
supabase db dump --remote="$PROJECT_REF" --schema supabase_migrations -f "$backup/history_schema.sql"
supabase db dump --remote="$PROJECT_REF" --schema supabase_migrations --data-only --use-copy -f "$backup/history_data.sql"
(cd "$backup" && sha256sum *.sql *.csv > SHA256SUMS && sha256sum -c SHA256SUMS)
```

ตรวจว่า Target ของ CLI ตรงโครงการก่อนใช้ผล หากไม่มีตารางประวัติ ประวัติไม่ครบ หรืออ่านไม่ได้ให้หยุดและเทียบ schema จริง ห้ามถือว่าเป็นฐานว่าง แยกสำรองไฟล์ Storage ทุก bucket ด้วยเครื่องมือที่ได้รับสิทธิ์ รวมรายการ path จำนวน ขนาดและ checksum เทียบกับ metadata ตรวจการป้องกันสลิป รูปแชท ภาพจัดส่ง ห้ามทำ bucket ส่วนตัวให้สาธารณะ ตรวจขอบเขต auth.users, identities, triggers, policies และการตั้งค่าบริการที่ไม่มีใน SQL dump แยกเสมอ

## 3. ซ้อมคืนสำเนาลงฐานว่างและเลือกส่วนต่าง

ผู้ดูแลตรวจ dump ก่อนใช้ โดยเฉพาะ roles, owner, extension, schema ของบริการและ trigger ที่อาจส่งข้อมูลออก กั้นเครือข่ายออก ปิดการส่งข้อความและการรับเงินจริงของฐานซ้อม ใช้สำเนาทำงานเมื่อจำเป็นต้องปรับความเข้ากันได้ ห้ามแก้ต้นฉบับหรือข้ามข้อผิดพลาด คำสั่งกู้ด้านล่างใช้เฉพาะฐานซ้อมว่างที่รองรับ dump และไม่มีประวัติซ้ำ

```bash
(cd "$backup" && sha256sum -c SHA256SUMS)
psql -X "service=$RESTORE_SERVICE" -v ON_ERROR_STOP=1 --single-transaction \
  -f "$backup/roles.sql" -f "$backup/schema.sql" -f "$backup/data.sql" \
  -f "$backup/history_schema.sql" -f "$backup/history_data.sql"
psql -X "service=$RESTORE_SERVICE" -v ON_ERROR_STOP=1 --csv -f release/335/catalog.sql > "$work/restored.csv"
cmp "$backup/catalog.csv" "$work/restored.csv"
python3 release/335/delta.py "$backup/ledger.csv" "$work/review.csv"
```

ตรวจใบ review.csv ครบ 81 แถวกับ schema และนิยามฟังก์ชันจริง ประวัติฐานทดสอบมี 79 รุ่นที่จับคู่ด้วยเนื้อหาและ 2 เงื่อนไขประกอบนอกประวัติ ห้ามถือว่าปลายทางต้องใช้เท่ากัน สถานะ PRESENT ใช้ SKIP เมื่อผลมีอยู่แล้ว CONFLICT ต้องตรวจแก้ข้อขัดแย้งก่อนและห้าม APPLY หากอธิบายความแตกต่างไม่ได้ให้หยุด REVIEW จึงเลือก APPLY ได้เมื่อยืนยันว่าขาดจริง มิฉะนั้น SKIP โดยเฉพาะสองไฟล์ก่อนรุ่น 20261130020534 ห้ามนำฟังก์ชันเก่าไปเขียนทับตัวที่มีการป้องกันรุ่นใหม่แล้ว

เก็บคำตัดสินพร้อมเหตุผลของทุกแถวเป็นสำเนา decisions.csv ใส่คำเลือกในคอลัมน์ decision เท่านั้น ตรวจ diff ของ RLS, grants, schema, trigger และการตรวจ JWT แยกจาก fingerprint ตรวจ dependency ทุกรุ่นและบันทึก SHA-256 ของชุดที่ยอมรับ

```bash
python3 release/335/delta.py "$backup/ledger.csv" "$work/delta" \
  --decisions "$work/decisions.csv" --reviewed-commit "$REVIEWED_COMMIT"
```

ก่อนทั้งสองรอบ ให้ตรวจไฟล์ decisions.csv ตรงกับชุดที่ลงนามรับรองแล้ว เก็บ checksum ของไฟล์นี้แยกจากชุดทำงาน คำสั่ง --verify จะเทียบเนื้อหาและรายการไฟล์ทั้งหมดกับชุดที่เลือก ถ้าพบไฟล์ขาด เกิน หรือเปลี่ยนให้หยุด หากไม่มีส่วนต่างให้ข้ามการใช้ SQL ถ้ามีให้ตรวจทีละไฟล์ ห้ามใช้ประวัติทั้งหมดหรือสั่ง db push จากโฟลเดอร์เดิมโดยอัตโนมัติ ใช้คำสั่งนี้ซ้อมภายใต้ transaction เดียวเมื่อทุกไฟล์รองรับ และติดตามแต่ละรุ่นผ่านเครื่องมือจัดการ migration ของปลายทางเพื่อไม่ให้ลงซ้ำ

```bash
python3 -B release/335/delta.py "$backup/ledger.csv" "$work/delta" \
  --decisions "$work/decisions.csv" --reviewed-commit "$REVIEWED_COMMIT" --verify
if test -d "$work/delta"; then
  (cd "$work/delta" && sha256sum -c SHA256SUMS)
  args=()
  for f in "$work/delta"/*.sql; do args+=(-f "$f"); done
  psql -X "service=$RESTORE_SERVICE" -v ON_ERROR_STOP=1 --single-transaction "${args[@]}"
fi
```

เทียบยอดและจำนวนบิล กะ ยอดแยกช่องทาง ของคงเหลือ ล็อต ต้นทุน คูปองและไฟล์ก่อนและหลัง รายการต้นทุนไม่ครบต้องไม่สร้างตัวเลขย้อนหลัง ตรวจผู้มีสิทธิ์และผู้ถูกปฏิเสธเฉพาะส่วนเปลี่ยน ถ้าไม่ตรงห้ามติดตั้ง เก็บเวลาในการกู้และผลตรวจให้เจ้าของรับทราบ

## 4. เตรียมเว็บและ Edge ของรุ่นอนุมัติ

```bash
export REVIEWED_COMMIT REVIEWED_ORIGIN REVIEWED_API REVIEWED_PUBLIC_KEY
node release/335/stage.mjs "$work/candidate" --prepare
(cd "$work/candidate" && sha256sum -c SHA256SUMS)
```

ตรวจ release.json ให้ simulation เป็น false, SHA และปลายทางตรง ตรวจว่าไฟล์เว็บไม่มี test endpoint, key สิทธิ์สูงและหน้าวินิจฉัย 334 ตัวจัดชุดผูก staff-accounts กับ API ที่ระบุและอนุญาตเฉพาะ origin ที่ตรวจแล้วทั้งห้าฟังก์ชัน ใช้ origin เดียวกับเว็บที่ลูกค้าใช้ ตรวจ dependency lock, RATE_LIMIT_SALT และ secrets ที่ระบบจัดให้ก่อนติดตั้ง ห้ามใช้ค่าสุ่มแทนค่าที่ต้องคงเดิม ตรวจการยืนยัน JWT และการตรวจภายในแต่ละฟังก์ชันให้สอดคล้องกับนโยบายที่อนุมัติ โดยเฉพาะลูกค้าที่ไม่ล็อกอิน ไม่ปิดการตรวจ JWT รวมทั้งโครงการ

## 5. ติดตั้งและย้อนกลับภายใต้คำอนุมัติเฉพาะ

ก่อนสลับรุ่น อ่าน ledger และ catalog ซ้ำ ตรวจว่ายังตรงกับชุดซ้อม ปิดรับการเขียน ตรวจยอดตัดรอบและสำรองล่าสุด หากฐานเปลี่ยนให้หยุดทบทวนส่วนต่าง ใช้เฉพาะ SQL ที่ผ่านการซ้อมและมีแผนบันทึกประวัติของระบบจริง ตัวอย่างคำสั่งต่อไปนี้ใช้เมื่อผ่านเงื่อนไขครบและได้รับอนุมัติสำหรับเป้าหมายนั้นแล้วเท่านั้น

```bash
test "${APPROVED_TARGET:?}" = "$PROJECT_REF"
test "${APPROVED_SHA:?}" = "$REVIEWED_COMMIT"
python3 -B release/335/delta.py "$backup/ledger.csv" "$work/delta" \
  --decisions "$work/decisions.csv" --reviewed-commit "$REVIEWED_COMMIT" --verify
if test -d "$work/delta"; then
  (cd "$work/delta" && sha256sum -c SHA256SUMS)
  args=()
  for f in "$work/delta"/*.sql; do args+=(-f "$f"); done
  test "${#args[@]}" -gt 0
  psql -X "service=$SOURCE_SERVICE" -v ON_ERROR_STOP=1 --single-transaction "${args[@]}"
fi
(cd "$work/candidate" && sha256sum -c SHA256SUMS)
```

การใช้ psql ไม่ลง ledger ให้เอง ต้องบันทึกรุ่นที่ใช้จริงในระบบควบคุมการเปลี่ยนแปลงและตรวจเทียบก่อนดำเนินการต่อ ห้ามสร้างประวัติเท็จ ถ้าปลายทางใช้เครื่องมือบังคับลง ledger ให้ใช้ช่องทางนั้นแทน psql ตั้งแต่รอบซ้อม ห้ามใช้สองวิธีกับ SQL เดียวกัน

เตรียม config ของ Edge จากนโยบายที่ผ่านการตรวจในโฟลเดอร์ candidate ก่อนเลือกฟังก์ชัน ห้าม deploy ถ้ายังยืนยันผลต่าง JWT, secrets และ origin ไม่ได้ ตัวอย่างใช้ทีละชื่อใน release.json โดยตรวจผลก่อนเปลี่ยนรายการต่อไป

```bash
(cd "$work/candidate" && supabase functions deploy "${REVIEWED_FUNCTION:?}" --remote="$PROJECT_REF")
```

นำเฉพาะ web จากชุดที่ตรวจแล้วขึ้นผ่านวิธีเผยแพร่เดิมของ Cloudflare Pages ที่เจ้าของอนุมัติ ไม่เปลี่ยนประเภทโครงการหรือแก้ main หากช่องทางเดิมไม่รองรับให้หยุด ตรวจไฟล์จาก URL จริงเทียบ SHA-256 พร้อมตรวจว่าไม่มีการส่งไปโครงการทดสอบ เปิดเฉพาะช่องทางที่ผ่านการรับรอง

สำหรับ QR ให้เปรียบเทียบบิลค้างที่มีอยู่ด้วยเลขบิล สถานะ ยอดสุทธิ ผู้รับ และเงื่อนไขสลิปในระบบที่ควบคุมสิทธิ์เท่านั้น หากหน้ารับออเดอร์ออนไลน์ใน POS ขาดข้อมูลสลิป ให้พักเส้นทางนี้ก่อน ห้ามข้ามการตรวจเงินเข้าและเงื่อนไขแนบสลิป ใช้เว็บที่อ่าน QR เดิมครบทั้งสองชนิดและฐานที่ส่งสถานะการแนบได้ ตรวจความเข้ากันได้ในฐานซ้อมก่อนคืนบริการ

หากมีปัญหาก่อน commit ให้หยุด transaction หาก commit แล้วให้หยุดรับงานที่กระทบ เก็บ snapshot หลังเกิดเหตุและรายการหลังตัดยอด ตรวจความเข้ากันได้ก่อนคืนเว็บผ่าน Deployments → Rollback to this deployment คืน Edge จากรุ่นก่อนตามชื่อและค่าที่สำรองไว้ ห้ามลดสิทธิ์ป้องกันเดิม ฐานข้อมูลให้ใช้การแก้ส่วนต่างที่ตรวจแล้วหรือกู้ลงฐานแยกและกระทบยอดตาม [เกณฑ์ย้อนกลับ](335-plan.md) ห้ามเขียนทับรายการหลังจุดสำรอง ห้ามโอนเงินระหว่างตรวจ

เอกสารอ้างอิง [Supabase Backup & Restore](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore) · [Supabase CLI](https://supabase.com/docs/reference/cli/) · [Cloudflare rollback](https://developers.cloudflare.com/pages/configuration/rollbacks/)
