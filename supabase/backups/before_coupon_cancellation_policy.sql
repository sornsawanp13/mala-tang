CREATE OR REPLACE FUNCTION public.record_order_promotion_redemption_329()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE app jsonb; app_ids uuid[];
BEGIN
  IF NEW.order_status='cancelled' AND OLD.order_status IS DISTINCT FROM 'cancelled' THEN
    DELETE FROM public.promotion_redemptions WHERE order_id=NEW.id;
    RETURN NEW;
  END IF;
  IF NEW.order_status IS DISTINCT FROM 'cancelled'
     AND (NEW.promotion_ids_329 IS DISTINCT FROM OLD.promotion_ids_329
          OR NEW.promotion_applications_329 IS DISTINCT FROM OLD.promotion_applications_329
          OR OLD.promotion_id IS DISTINCT FROM NEW.promotion_id) THEN
    IF jsonb_typeof(coalesce(NEW.promotion_applications_329,'[]'::jsonb))='array'
       AND jsonb_array_length(coalesce(NEW.promotion_applications_329,'[]'::jsonb))>0 THEN
      FOR app IN SELECT value FROM jsonb_array_elements(NEW.promotion_applications_329) LOOP
        INSERT INTO public.promotion_redemptions(promotion_id,order_id,customer_key_hash,channel,discount_amount)
        VALUES((app->>'promotion_id')::uuid,NEW.id,
          CASE WHEN nullif(regexp_replace(coalesce(NEW.customer_phone,''),'[^0-9]','','g'),'') IS NULL THEN NULL
            ELSE encode(extensions.digest(regexp_replace(NEW.customer_phone,'[^0-9]','','g'),'sha256'),'hex') END,
          coalesce(nullif(current_setting('mala.promotion_channel',true),''),'online'),
          coalesce((app->>'discount_amount')::numeric,0)) ON CONFLICT(promotion_id,order_id) DO NOTHING;
      END LOOP;
    ELSIF NEW.promotion_id IS NOT NULL THEN
      INSERT INTO public.promotion_redemptions(promotion_id,order_id,customer_key_hash,channel,discount_amount)
      VALUES(NEW.promotion_id,NEW.id,NULL,coalesce(nullif(current_setting('mala.promotion_channel',true),''),'online'),NEW.discount_amount)
      ON CONFLICT(promotion_id,order_id) DO NOTHING;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$
;
