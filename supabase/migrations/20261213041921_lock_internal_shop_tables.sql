-- The backend and guarded routines own these records. RLS stays enabled.
revoke all privileges on table
  public.order_request_limits, public.order_v5_requests,
  public.pos_display_sessions, public.pos_qr_sales,
  public.staff_login_limits, public.staff_session_revocations
from public, anon, authenticated;
