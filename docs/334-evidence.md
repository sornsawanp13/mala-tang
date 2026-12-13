# หลักฐานการทดสอบ 334

ตรวจวันที่ 13 ธันวาคม 2569 เวลาไทย ตั้งแต่ 16.01 น. บน `test-order-system` และ `mala-tang-test` เท่านั้น เริ่มจาก `e0064d0` ที่เป็นรุ่นของเว็บใน [ตารางผล](334-results.csv) การแก้ไขหลังจากนั้นในรอบนี้อยู่ในชุดทดสอบและเอกสาร ผลที่ผ่าน 21 กลุ่มนับตามวัตถุประสงค์ 01–21 แต่ละกลุ่มมีหลักฐานย่อยหลายชั้น ไม่บวกคำขอ HTTP หรือผลจำลองซ้ำเป็นจำนวนกลุ่ม

## ตรวจจริงกับระบบทดสอบ

| ชุด | ผลที่วัดได้ |
|---|---|
| [สิทธิ์ตามบทบาท](../tests/role_routes_batch.py) | เจ้าของ QA บัญชีแรกและบัญชีที่สอง แคชเชียร์ ครัว และผู้ส่ง ผ่านบัญชีละ 169 กรณี รวม 845 แยกต่อบทบาทเป็น 58 คำขอตาราง 101 RPC 5 Edge และ Storage 5 หมวด |
| ผู้ไม่ลงชื่อเข้าใช้ | 98/98 แยกเป็นตาราง 59, RPC 29, Edge 5 และ Storage 5 |
| [RPC ลูกค้า](../tests/customer_rpc_batch.py) และ [RPC ส่วนตัว](../tests/private_rpc_batch.py) | ตามลำดับ 32/32 และปฏิเสธถูกต้อง 76/76 ตรวจเพิ่ม [คำสั่งเขียนของผู้ไม่ล็อกอิน](../tests/feature_write_batch.py) 5/5 |
| [Edge](../tests/edge_access_batch.py) | คำขอทดสอบรูปแบบไม่ครบถูกปฏิเสธตามเกณฑ์ สลิปและภาพแชท 415, ขอ URL ภาพและสร้างบิล 400, บัญชีพนักงาน 401 รวมกรณี RPC ที่สงวนไว้ 4 คำขอได้ 401 |
| [ตรวจการครอบคลุม](../tests/route_coverage.py) | พบชุดทดสอบตรงกับชื่อและจำนวนอาร์กิวเมนต์ 137 รูปแบบใน 135 ชื่อ เป็นการเทียบรายการ ไม่ใช้แทนผลเรียกทุกการเขียนผ่านเครือข่าย |
| [สิทธิ์ฐานข้อมูล](../supabase/test-bootstrap/qa-api-grants.sql) | 174 นิยามรวม trigger 37, นโยบาย public 115 และ Storage 16, [การอ่าน](../supabase/test-bootstrap/qa-role-visibility.sql) 54 ตาราง × 6 บทบาท รวม 324 คู่ ตรวจ [การเรียกฟังก์ชัน](../supabase/test-bootstrap/qa-rpc-isolation.sql) 96 รายการ × 3 บทบาท |
| Security Advisor | 0 ERROR และ 1 WARN เรื่อง `auth_leaked_password_protection` คงแผนบริการเดิม ไม่มีการปิดการตรวจความปลอดภัย |
| [หน้าร้าน Preview](../tests/preview_closed_shop.py) | เมื่อขายออนไลน์ปิดอยู่ เห็นข้อความแจ้งและปุ่มสั่งถูกปิด หลังร้านยังมีหน้าลงชื่อเข้าใช้ |

บัญชีที่ใช้ทดสอบ HTTP เป็นบัญชี QA ที่มีอยู่เดิม หมุนรหัสชั่วคราวเฉพาะบัญชี QA ที่ระงับและไม่มีเซสชัน เปิดสิทธิ์ทีละบทบาท ออกจากระบบ ปิดใช้งาน และคืนสิทธิ์เดิม ตรวจหลังจบไม่พบเซสชันหรือบัญชี QA ชั่วคราวเปิดค้าง ไม่มีการบันทึกรหัสผ่าน ข้อมูลรับเงินหรือรายละเอียดลูกค้าในไฟล์ผล

## เบราว์เซอร์และอุปกรณ์จำลอง

| การทดสอบ | หลักฐาน |
|---|---|
| `node --test tests/*.test.mjs` | ผ่าน 24 ข้อ ไม่ผ่าน 0 ข้าม 0 รวมการแจ้งเตือน การเงิน การพิมพ์และเงื่อนไขการชำระเงิน |
| [เมนูและสิทธิ์](../tests/staff_navigation_browser.py) | Chromium บน Build โดยจำลอง API ทดสอบไม่มีค่า QA_SWITCH_BATCH และค่า 1, alerts, export, store, catalog, settings, owner-save, acceptance, rates, signage รวม 11 ชุด เมนู 4 บทบาทที่ 390×844, 768×1024, 1366×768 และรายงาน 10 มุมมอง |
| [จอลูกค้า](../tests/display_browser.py) และ [การตั้งเขต](../tests/zone_edit_browser.py) | ส่งยอดระหว่างแท็บ ปิดจอ ซ่อน QR รับเงิน ทอน กลับหน้าต้อนรับ แก้ไขเขตและตรวจข้อมูลค้างบนหน้าจอจำลอง |
| ทดสอบราคาเพิ่มเติมในสี่หน้า | ใช้ชุดจำลองแยกเฉพาะรอบนี้ เปิดหลังร้าน ออนไลน์ POS จอลูกค้า กำหนดเขตเวลาเครื่องต่างจากไทย เปรียบเทียบ 75, 73.50, 72 และ 90 บาท รวมข้อมูลที่ส่งไปจอ เลื่อนสถานะหมดโปรใน API จำลองโดยไม่กดรีเฟรช ส่วนเวลาหมดโปรจริงใน SQL ตรวจแยกด้วย [วงจรราคา](../supabase/test-bootstrap/qa-weight-price-lifecycle.sql) |
| [อุปกรณ์และตะกร้า](../tests/device_334_browser.py) | ผ่าน 8 กรณี gps, retry, none, optional, required, reconnect, scale และ scan ทดสอบการขาดคำตอบหลังส่งแล้วใช้คำขอเดิมหลังเชื่อมใหม่ มีประวัติ 1 รายการ อ่าน QR จากภาพในหน่วยความจำด้วย ZXing ตรวจยอด 15 บาท รหัสเงินและ CRC ไม่มีการติดต่อธนาคาร |
| หน้าจัดส่ง | ตรวจพื้นที่หน้าเว็บไม่ล้นแนวนอน 320×568, 360×800, 390×844, 430×932, 844×390, 768×1024, 1024×768, 1366×768, 1920×1080 ครอบคลุมขนาดตัวแทน ไม่รับรองทุกรุ่นหรือทุกระบบปฏิบัติการ |
| [PWA](../tests/pwa_browser.py) | ปิดเซิร์ฟเวอร์จำลองแล้วโหลดหน้าแคชได้ 3 ขนาด ตรวจเพิ่มเติมว่าปิดรับคำสั่งขณะออฟไลน์ แคชไม่มีข้อมูล API และโหลดรายการได้อีกเมื่อเครือข่ายกลับมา |
| [พิมพ์](../tests/print_334_browser.py) | เรียกโมดูลพิมพ์จริง ตรวจ DOM และ PDF ในหน่วยความจำ 4 แบบด้วย PyMuPDF ตรวจขนาด ขอบ หมายเหตุ และผู้คิดเงิน ตรวจได้ถึงคำสั่งพิมพ์ ไม่มีสัญญาณตอบกลับจากลิ้นชัก เครื่องชั่งใช้การป้อนค่าน้ำหนักสุทธิจำลองในตัวเลือกกรัม |
| ไฟล์ภาพ | ใช้รูปที่สร้างในเครื่องและ API จำลองสำหรับหน้าแนบสลิป ส่วน Storage ตรวจ HTTP รายการไฟล์ สิทธิ์และการลงทะเบียนข้อมูลไฟล์ใน SQL ไม่มีการอัปโหลดภาพส่วนตัวหรือตรวจฮาร์ดแวร์กล้อง |

ทดสอบจาก Build สาขาทดสอบด้วย Python Playwright และ Chromium กำหนด CHROMIUM_PATH ตามเครื่อง กรณีสแกนใช้ Pillow และ zxing-cpp เฉพาะเครื่องทดสอบ การจำลองหน้าเว็บกับการตรวจธุรกรรมฐานข้อมูลเป็นคนละส่วนกัน การสร้างบิล การชำระ การเปลี่ยนสต็อกและการรับส่งภาพเชิงบวกผ่านระบบเครือข่ายจริงครบเส้นทางยังไม่ได้ทำในรอบนี้ เพื่อคงข้อมูลและช่องทางที่ปิดไว้

## ฐานข้อมูล 51 ชุด

รันไฟล์ใน [supabase/test-bootstrap](../supabase/test-bootstrap) โดยชื่อในตารางแทนส่วนกลางของ `qa-ชื่อ.sql` ทุกธุรกรรมจบด้วย ROLLBACK สรุปตามสถานะหลังแก้ชุดทดสอบ ตัวเลขลำดับบิลใน PostgreSQL อาจข้ามได้แม้ย้อนกลับ การตรวจนับอ้างอิงจำนวนบิลจริง

| การเตรียมก่อนรัน | จำนวน | ชื่อชุด |
|---|---:|---|
| สิทธิ์ตามสภาพร้านเดิม | 10 | api-grants, feature-staff-access, internal-table-grants, role-private-reads, role-sauce-read, role-visibility, rpc-isolation, shop-session-boundary, staff-lifecycle, staff-storage |
| ใส่เงื่อนไขเปิดช่องทางในธุรกรรมเท่านั้น | 33 | acceptance-switch, access-boundaries, category-quota-final, chat-review-batch, contact-checkout, cost-checkout, coupon-cancellation, delivery-cod, delivery-switch-batch, display-roles, effective-payments-and-shifts, feature-order-lifecycle, feature-switches, finance-periods, finance-switch-batch, hidden-finance-continuity, inventory-operations, missing-recipe, online-cash-rehearsal, online-promotion-checkout, order-content-switches, owner-menu-batch, pos-promotion-final, pos-reconciliation, pos-slip-settlement, pos-switch-batch, proof-policies, public-promotion-reads, qr-channel-snapshots, signage-access, stale-cart-switches, storefront-hours, weight-offer-price |
| สคริปต์เตรียมค่าเอง | 2 | weight-price-lifecycle, zone-edit |
| แก้เงื่อนไขทดสอบแล้วรันเฉพาะจุด | 2 | feature-promotion-types, weight-and-pickup |
| กรณีเพิ่มสำหรับ 334 | 4 | conversation-roundtrip, driver-handoff, owner-concurrency, shift-roundtrip |

ในกลุ่มที่ต้องเปิดช่องทาง ใส่คำสั่งต่อไปนี้หลัง BEGIN แต่ละจุดในสคริปต์ของระบบทดสอบก่อนรันรวมทั้งไฟล์จนถึง ROLLBACK การตั้งสวิตช์ QR เพียงอย่างเดียวยังใช้งานไม่ได้หากไม่กำหนดผู้รับ การทดสอบ QR ใช้ข้อมูลจำลองในธุรกรรมเท่านั้น

```sql
update public.sales_configuration
set online_enabled=true, delivery_enabled=true, cod_enabled=true, coupons_enabled=true
where id=1;
update public.payment_configuration set qr_enabled=true where id=1;
```

### กรณีที่ตรวจเพิ่มและปัญหาที่พบ

- เมื่อเริ่มด้วยสถานะปิดออนไลน์และ QR สคริปต์การขายและสลับวิธีรับเงินติดเงื่อนไขป้องกันการขาย จึงเปิดเฉพาะในธุรกรรมของชุดที่ต้องใช้ ไม่มีการเปลี่ยนค่าถาวร
- [โปร 10 ประเภท](../supabase/test-bootstrap/qa-feature-promotion-types.sql) เดิมเลือกตัวอย่างกว้างจนรวมโปรน้ำหนักอีกตัว แยกตัวอย่างมาตรฐานออกจากโปรราคาต่อขีด ตรวจปิดแล้วเปิดกลับรวม 20 คู่ผ่าน [โปรส่งฟรี](../supabase/test-bootstrap/qa-weight-and-pickup.sql) ตรวจว่าใช้ได้กับการส่งจริงในแบบจำลอง ปฏิเสธที่ POS และไม่มีบิลเพิ่ม
- [กะเดียวครบวงจร](../supabase/test-bootstrap/qa-shift-roundtrip.sql) เปิดซ้ำถูกกัน บิล QR ยกเลิกซ้ำคืนสินค้า 1 ครั้ง รับเองถูกปฏิเสธเห็นเหตุผล อีกบิลรับเงินผ่าน POS ครัวทำเสร็จ ติดตามได้ ปิดกะขณะปิด POS ยอด 100 + 15 = 115 บาท
- [ส่งต่องานจัดส่ง](../supabase/test-bootstrap/qa-driver-handoff.sql) สิทธิ์ผู้ส่งเดิมหมดทันที ตรวจบังคับหลักฐาน การลงทะเบียนข้อมูลภาพ COD และสถานะที่ลูกค้าเห็น
- [เจ้าของสองบัญชี](../supabase/test-bootstrap/qa-owner-concurrency.sql) จำลองการเขียนจากข้อมูลรุ่นเดียวกันตามลำดับในธุรกรรมเดียว ตรวจว่าราคาไม่ถูกทับและสิทธิ์เจ้าของยังอยู่ [แชทและรีวิว](../supabase/test-bootstrap/qa-conversation-roundtrip.sql) ข้อความถึงทั้งสองฝ่าย รีวิวได้ครั้งเดียว ตอบและซ่อนสำเร็จ
- [ต้นทุน](../supabase/test-bootstrap/qa-cost-checkout.sql) ตรวจประวัติ 10 บิลต้นทุนขาดรวม 416.50 บาท กำไรเป็นค่าว่าง ทดสอบบิลใหม่แบบผสม 2 ใบด้วยข้อมูล QA ในธุรกรรมเท่านั้น ยอดขาย 65 ต้นทุน 17 กำไร 48 บาทต่อใบ เปลี่ยนต้นทุนปัจจุบันแล้วยอดเดิมไม่เปลี่ยน
- ตรวจหลังจบ ค่าฟีเจอร์ตรงก่อนเริ่ม บิลเดิม 43 ใบรับเงิน 15 กะเปิด 0 บัญชีชั่วคราวที่เปิดค้าง 0 ราคาฐาน 25 บาทต่อขีด POS เงินสดเปิด การขายออนไลน์ QR และระบบที่ยังไม่มีค่าร้านคงปิด

## Build และ Preview

ตรวจหัวสาขา GitHub และ preview-version.json ตรงกันที่ b9e809e และ a3226e3 ทั้งสองกรณี Vite แปลง 131 โมดูลและเทียบไฟล์ Preview ตรงกับ Build ในเครื่องแบบรายไบต์ 5/5 ตารางแสดง SHA-256 ของไฟล์ที่ใช้เทียบก่อนบันทึกเอกสาร เมื่อตรวจรุ่นที่รวมเอกสารให้เทียบ [Preview](https://test-order-system.mala-tang.pages.dev/preview-version.json) กับ [หัวสาขา](https://github.com/sornsawanp13/mala-tang/commits/test-order-system)

| ไฟล์ | SHA-256 |
|---|---|
| index-DedtTwUA.js | `9cd686a027654e60acc5be192dca8decc8292322808d667826d9995b8872f0e6` |
| index-SpCXYVYh.css | `a23ceeba8a23ba40f3e9143448a50f3b73b1eef7c93dda0f2dca06fb1ebea72d` |
| media-vendor-D7eTSxKI.js | `27a2cc2f4ff4a82786cf2e791475d1511531e230f670710f743bdfbfd99f998d` |
| react-vendor-8E5KldgP.js | `f53ba785e3980a95865613931a901371e304af1ee77dc418c213b8d2f39c6362` |
| supabase-vendor-DNRf-bvf.js | `cdd59d7c4fff522953225ee094ac8d39ac4176d415023bc70d0def8ea53f8c47` |
