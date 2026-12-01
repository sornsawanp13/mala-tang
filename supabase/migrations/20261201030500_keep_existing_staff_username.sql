CREATE OR REPLACE FUNCTION public.update_staff_account(p_user_id uuid, p_username text, p_display_name text, p_permissions jsonb, p_is_active boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_old jsonb;
    v_new jsonb;
BEGIN
    IF NOT COALESCE(public.can_manage_staff(), false) THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;

    IF NOT public.valid_staff_username(p_username) AND NOT EXISTS (
        SELECT 1 FROM public.admin_users
        WHERE user_id = p_user_id AND username = p_username AND role = 'staff'
    ) THEN
        RAISE EXCEPTION 'Invalid username';
    END IF;

    IF NOT public.valid_staff_permissions(p_permissions) THEN
        RAISE EXCEPTION 'Invalid permissions';
    END IF;

    IF NULLIF(btrim(p_display_name), '') IS NULL
       OR length(p_display_name) > 100
       OR p_is_active IS NULL
    THEN
        RAISE EXCEPTION 'Invalid staff details';
    END IF;

    SELECT to_jsonb(a)
    INTO v_old
    FROM public.admin_users AS a
    WHERE user_id = p_user_id
      AND role = 'staff'
      AND deleted_at IS NULL
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Staff account unavailable';
    END IF;

    UPDATE public.admin_users
    SET username = lower(btrim(p_username)),
        display_name = btrim(p_display_name),
        permissions = p_permissions,
        is_active = p_is_active,
        updated_at = now(),
        disabled_at = CASE
            WHEN p_is_active THEN NULL
            ELSE COALESCE(disabled_at, now())
        END,
        disabled_by = CASE
            WHEN p_is_active THEN NULL
            ELSE COALESCE(disabled_by, auth.uid())
        END
    WHERE user_id = p_user_id
      AND role = 'staff'
      AND deleted_at IS NULL;

    SELECT to_jsonb(a)
    INTO v_new
    FROM public.admin_users AS a
    WHERE user_id = p_user_id;

    INSERT INTO public.staff_activity_logs (
        actor_user_id,
        action,
        entity_type,
        entity_id,
        old_data,
        new_data
    )
    VALUES (
        auth.uid(),
        'update_staff_account',
        'staff',
        p_user_id::text,
        v_old,
        v_new
    );

    RETURN true;
END;
$function$

