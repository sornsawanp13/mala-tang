-- Keep internal helper entry points off the public PostgREST surface.
-- The public quote RPC and the audited trigger continue to work through their
-- owning SECURITY DEFINER routines and trigger context.
REVOKE ALL ON FUNCTION public.audit_promotion_change() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delivery_zone_fee(double precision, double precision) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.delivery_zone_fee(double precision, double precision) TO service_role;
