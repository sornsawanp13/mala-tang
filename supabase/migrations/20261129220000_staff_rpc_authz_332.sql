-- Bind staff account management RPCs to the authenticated caller.
-- All updates are additive function replacements; no account rows are deleted or rewritten.
CREATE OR REPLACE FUNCTION public.register_staff_account(
    p_user_id uuid,
    p_username text,
    p_display_name text,
    p_permissions jsonb,
    p_created_by uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
    IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_created_by THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.admin_users
        WHERE user_id = p_created_by AND role = 'owner'
          AND is_active = true AND must_change_password = false AND deleted_at IS NULL
    ) THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;

    IF NOT public.valid_staff_username(p_username)
       OR NOT public.valid_staff_permissions(p_permissions)
       OR NULLIF(btrim(p_display_name), '') IS NULL
       OR length(p_display_name) > 100 THEN
        RAISE EXCEPTION 'Invalid staff details';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = p_user_id) THEN
        RAISE EXCEPTION 'Auth account not found';
    END IF;

    INSERT INTO public.admin_users (
        user_id, username, display_name, role, permissions, is_active,
        must_change_password, created_by, created_at, updated_at
    ) VALUES (
        p_user_id, lower(btrim(p_username)), btrim(p_display_name), 'staff',
        p_permissions, true, true, p_created_by, now(), now()
    );

    INSERT INTO public.staff_activity_logs (
        actor_user_id, action, entity_type, entity_id, new_data
    ) VALUES (
        p_created_by, 'create_staff_account', 'staff', p_user_id::text,
        jsonb_build_object('username', lower(btrim(p_username)),
          'display_name', p_display_name, 'permissions', p_permissions)
    );
    RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.require_staff_password_change(
    p_user_id uuid,
    p_owner_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
    IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_owner_id THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.admin_users
        WHERE user_id = p_owner_id AND role = 'owner' AND is_active = true
          AND must_change_password = false AND deleted_at IS NULL
    ) THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;
    UPDATE public.admin_users
    SET must_change_password = true, updated_at = now()
    WHERE user_id = p_user_id AND role = 'staff' AND is_active = true AND deleted_at IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'Staff account unavailable'; END IF;

    INSERT INTO public.staff_activity_logs(actor_user_id, action, entity_type, entity_id)
    VALUES (p_owner_id, 'require_password_change', 'staff', p_user_id::text);
    RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finish_staff_password_change(p_user_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
    IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;
    UPDATE public.admin_users
    SET must_change_password = false, password_changed_at = now(), updated_at = now()
    WHERE user_id = p_user_id AND is_active = true AND deleted_at IS NULL AND role = 'staff';
    IF NOT FOUND THEN RAISE EXCEPTION 'Staff account unavailable'; END IF;
    INSERT INTO public.staff_activity_logs(actor_user_id, action, entity_type, entity_id)
    VALUES (p_user_id, 'change_password', 'staff', p_user_id::text);
    RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_staff_login(p_user_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
    IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;
    UPDATE public.admin_users
    SET last_login_at = now()
    WHERE user_id = p_user_id AND is_active = true AND role IN ('owner', 'staff')
      AND deleted_at IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'Account unavailable'; END IF;
    INSERT INTO public.staff_activity_logs(actor_user_id, actor_username, action, entity_type, entity_id)
    SELECT user_id, coalesce(username, display_name), 'staff_login', 'staff', user_id::text
    FROM public.admin_users WHERE user_id = p_user_id;
    RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.register_staff_account(uuid,text,text,jsonb,uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.require_staff_password_change(uuid,uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.finish_staff_password_change(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_staff_login(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_staff_account(uuid,text,text,jsonb,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.require_staff_password_change(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.finish_staff_password_change(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_staff_login(uuid) TO authenticated;

