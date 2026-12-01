-- Register the existing staff permissions used by the order, POS and delivery RPCs.
-- This defines choices for the owner. It does not grant a permission to any account.
insert into public.staff_permission_catalog(permission_key, permission_name, permission_group)
values ('collect_pos_payments','รับชำระเงินผ่าน POS','POS'),
       ('manage_orders','จัดการออเดอร์และงานครัว','ออเดอร์'),
       ('view_orders','ดูออเดอร์','ออเดอร์'),
       ('edit_order_notes','แก้ไขหมายเหตุออเดอร์','ออเดอร์'),
       ('deliver_orders','จัดส่งออเดอร์ที่ได้รับมอบหมาย','จัดส่ง'),
       ('confirm_delivery_cash','ยืนยันรับเงินสดปลายทาง','จัดส่ง')
on conflict (permission_key) do nothing;
