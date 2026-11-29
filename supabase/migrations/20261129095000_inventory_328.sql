ALTER TABLE public.inventory_resources
  ADD COLUMN category_id_328 uuid REFERENCES public.product_categories(id),
  ADD COLUMN image_url_328 text;

ALTER TABLE public.stock_movements
  ADD COLUMN unit_cost_328 numeric,
  ADD COLUMN operation_328 text CHECK (operation_328 IN ('waste','production_out'));

ALTER TABLE public.inventory_recipe_parts ADD COLUMN active_328 boolean NOT NULL DEFAULT true;

CREATE TABLE public.inventory_preferences_328 (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  stock_view text NOT NULL CHECK(stock_view IN ('table','cards','category','dashboard','compact','gallery','warehouse','quick','board','split'))
);
ALTER TABLE public.inventory_preferences_328 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.inventory_preferences_328 FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.inventory_preferences_328 TO authenticated;
CREATE POLICY inventory_preferences_owner_self ON public.inventory_preferences_328 TO authenticated
  USING ((SELECT public.is_admin()) AND user_id=(SELECT auth.uid()))
  WITH CHECK ((SELECT public.is_admin()) AND user_id=(SELECT auth.uid()));

CREATE TABLE public.inventory_lots_328 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  item_kind text NOT NULL CHECK (item_kind IN ('ingredient','product','resource')),
  item_id uuid NOT NULL,
  lot_code text NOT NULL CHECK (char_length(btrim(lot_code)) BETWEEN 1 AND 100),
  expires_on date,
  remaining numeric NOT NULL CHECK (remaining >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX inventory_lots_328_item_idx ON public.inventory_lots_328(item_kind,item_id,expires_on,id);
ALTER TABLE public.inventory_lots_328 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.inventory_lots_328 FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.inventory_lots_328 TO authenticated;
CREATE POLICY inventory_lots_owner_read ON public.inventory_lots_328 FOR SELECT TO authenticated USING ((SELECT public.is_admin()));

CREATE TABLE public.inventory_lot_allocations_328 (
  movement_kind text NOT NULL CHECK (movement_kind IN ('ingredient','product','resource')),
  movement_id uuid NOT NULL,
  lot_id uuid NOT NULL REFERENCES public.inventory_lots_328(id),
  order_id uuid,
  movement_type text NOT NULL,
  quantity_change numeric NOT NULL CHECK (quantity_change <> 0),
  PRIMARY KEY (movement_kind,movement_id,lot_id)
);
CREATE INDEX inventory_lot_allocations_328_order_idx ON public.inventory_lot_allocations_328(order_id) WHERE movement_type='sale';
ALTER TABLE public.inventory_lot_allocations_328 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.inventory_lot_allocations_328 FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.inventory_lot_allocations_328 TO authenticated;
CREATE POLICY inventory_lot_allocations_owner_read ON public.inventory_lot_allocations_328 FOR SELECT TO authenticated USING ((SELECT public.is_admin()));

CREATE FUNCTION public.track_inventory_lots_328()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  v_row jsonb := to_jsonb(NEW);
  v_kind text := CASE WHEN v_row->>'resource_id' IS NOT NULL THEN 'resource'
    WHEN v_row->>'ingredient_id' IS NOT NULL THEN 'ingredient' ELSE 'product' END;
  v_item uuid := coalesce(v_row->>'resource_id',v_row->>'ingredient_id',v_row->>'product_id')::uuid;
  v_day date := (now() AT TIME ZONE 'Asia/Bangkok')::date;
  v_meta jsonb := nullif(current_setting('mala.stock_lot_328',true),'')::jsonb;
  v_target uuid;
  v_lot uuid;
  v_remaining numeric;
  v_take numeric;
  v_untracked numeric;
  v_sale_cost numeric;
  v_current_cost numeric;
  v_average_cost numeric;
  v_part record;
  v_operation text := coalesce(v_row->>'operation_328',NEW.movement_type);
  v_exclude_expired boolean := v_operation IN ('sale','stock_out','production_out');
BEGIN
  IF v_item IS NULL THEN RETURN NEW; END IF;
  IF v_meta->>'item_kind' IS DISTINCT FROM v_kind OR v_meta->>'item_id' IS DISTINCT FROM v_item::text THEN v_meta := NULL; END IF;
  v_target := (v_meta->>'target')::uuid;
  IF NEW.movement_type='cancel_return' THEN
    IF v_kind IN ('ingredient','product') AND NEW.order_id IS NOT NULL THEN
      SELECT (line_unit_costs_327->>v_item::text)::numeric INTO v_sale_cost
      FROM public.order_cost_snapshots WHERE order_id=NEW.order_id;
      SELECT unit_cost INTO v_current_cost FROM public.inventory_costs
      WHERE (CASE WHEN v_kind='ingredient' THEN ingredient_id ELSE product_id END)=v_item FOR UPDATE;
      IF v_sale_cost IS NOT NULL AND (NEW.stock_before=0 OR v_current_cost IS NOT NULL) THEN
        v_average_cost := round((NEW.stock_before*coalesce(v_current_cost,0)+NEW.quantity_change*v_sale_cost)/NEW.stock_after,8);
        IF v_kind='ingredient' THEN
          INSERT INTO public.inventory_costs(ingredient_id,unit_cost) VALUES(v_item,v_average_cost)
          ON CONFLICT(ingredient_id) DO UPDATE SET unit_cost=excluded.unit_cost,updated_at=now();
        ELSE
          INSERT INTO public.inventory_costs(product_id,unit_cost) VALUES(v_item,v_average_cost)
          ON CONFLICT(product_id) DO UPDATE SET unit_cost=excluded.unit_cost,updated_at=now();
        END IF;
      END IF;
    END IF;
    FOR v_part IN
      SELECT a.lot_id, -sum(a.quantity_change) AS qty
      FROM public.inventory_lot_allocations_328 a
      JOIN public.inventory_lots_328 l ON l.id=a.lot_id
      WHERE a.order_id=NEW.order_id AND a.movement_type='sale' AND l.item_kind=v_kind AND l.item_id=v_item
      GROUP BY a.lot_id ORDER BY a.lot_id
    LOOP
      INSERT INTO public.inventory_lot_allocations_328 VALUES(v_kind,NEW.id,v_part.lot_id,NEW.order_id,v_operation,v_part.qty)
      ON CONFLICT DO NOTHING;
      IF FOUND THEN
        UPDATE public.inventory_lots_328 SET remaining=remaining+v_part.qty WHERE id=v_part.lot_id;
      END IF;
    END LOOP;
  ELSIF NEW.quantity_change > 0 THEN
    IF NEW.movement_type IN ('stock_in','production_in') AND v_meta->>'code' IS NOT NULL THEN
      INSERT INTO public.inventory_lots_328(item_kind,item_id,lot_code,expires_on,remaining)
      VALUES(v_kind,v_item,v_meta->>'code',(v_meta->>'expires')::date,NEW.quantity_change)
      RETURNING id INTO v_lot;
      INSERT INTO public.inventory_lot_allocations_328 VALUES(v_kind,NEW.id,v_lot,NEW.order_id,v_operation,NEW.quantity_change);
    END IF;
  ELSE
    SELECT greatest(0,NEW.stock_before-coalesce(sum(remaining),0)) INTO v_untracked
    FROM public.inventory_lots_328 WHERE item_kind=v_kind AND item_id=v_item;
    v_remaining := -NEW.quantity_change;
    FOR v_part IN
      SELECT id,remaining FROM public.inventory_lots_328
      WHERE item_kind=v_kind AND item_id=v_item AND remaining>0
        AND (v_target IS NULL OR id=v_target)
        AND (NOT v_exclude_expired OR expires_on IS NULL OR expires_on>=v_day)
      ORDER BY expires_on NULLS LAST,created_at,id FOR UPDATE
    LOOP
      EXIT WHEN v_remaining<=0;
      v_take := least(v_remaining,v_part.remaining);
      UPDATE public.inventory_lots_328 SET remaining=remaining-v_take WHERE id=v_part.id;
      INSERT INTO public.inventory_lot_allocations_328 VALUES(v_kind,NEW.id,v_part.id,NEW.order_id,v_operation,-v_take);
      v_remaining := v_remaining-v_take;
    END LOOP;
    IF v_remaining > (CASE WHEN v_target IS NULL THEN v_untracked ELSE 0 END) THEN
      RAISE EXCEPTION 'สต็อกล็อตที่ใช้ได้ไม่พอ กรุณาตรวจสอบล็อตที่หมดอายุ';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.track_inventory_lots_328() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER stock_movements_lots_328 AFTER INSERT ON public.stock_movements
FOR EACH ROW EXECUTE FUNCTION public.track_inventory_lots_328();
CREATE TRIGGER resource_movements_lots_328 AFTER INSERT ON public.inventory_resource_movements
FOR EACH ROW EXECUTE FUNCTION public.track_inventory_lots_328();

CREATE FUNCTION public.change_stock_328(
  p_kind text,p_item uuid,p_quantity numeric,p_movement text,p_unit uuid DEFAULT NULL,
  p_total_cost numeric DEFAULT NULL,p_note text DEFAULT NULL,p_lot_code text DEFAULT NULL,
  p_expires date DEFAULT NULL,p_lot_id uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  v_name text; v_before numeric; v_after numeric; v_change numeric; v_cost numeric; v_movement_cost numeric;
  v_factor numeric := 1; v_result jsonb; v_previous text := coalesce(current_setting('mala.stock_lot_328',true),'');
  v_code text := nullif(btrim(p_lot_code),'');
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
  IF p_kind IS NULL OR p_kind NOT IN ('ingredient','product','resource') OR p_item IS NULL
    OR p_movement IS NULL OR p_movement NOT IN ('stock_in','stock_out','waste','adjustment')
    OR p_quantity IS NULL OR p_quantity=0 OR abs(p_quantity)>1000000000
    OR (p_movement<>'adjustment' AND p_quantity<0)
    OR (p_movement='stock_in' AND (p_total_cost IS NULL OR p_total_cost<0 OR p_total_cost>1000000000))
    OR (p_movement<>'stock_in' AND (p_total_cost IS NOT NULL OR coalesce(btrim(p_note),'')=''))
    OR char_length(coalesce(p_note,''))>500
    OR (p_movement<>'stock_in' AND (v_code IS NOT NULL OR p_expires IS NOT NULL))
    OR (p_expires IS NOT NULL AND v_code IS NULL) OR char_length(coalesce(v_code,''))>100
    OR (p_lot_id IS NOT NULL AND NOT (p_movement IN ('stock_out','waste') OR (p_movement='adjustment' AND p_quantity<0))) THEN
    RAISE EXCEPTION 'ตรวจสอบจำนวน เหตุผล ต้นทุน หรือล็อต';
  END IF;
  PERFORM set_config('mala.stock_lot_328',jsonb_build_object('item_kind',p_kind,'item_id',p_item,'code',v_code,'expires',p_expires,'target',p_lot_id)::text,true);

  IF p_kind='resource' THEN
    v_result := public.change_inventory_stock(p_item,p_unit,p_quantity,p_movement,p_total_cost,p_note);
    PERFORM set_config('mala.stock_lot_328',v_previous,true);
    RETURN v_result;
  END IF;

  IF p_kind='ingredient' THEN
    SELECT name,stock_grams INTO v_name,v_before FROM public.ingredients WHERE id=p_item FOR UPDATE;
  ELSE
    SELECT name,stock_quantity INTO v_name,v_before FROM public.products WHERE id=p_item FOR UPDATE;
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'ไม่พบสินค้าในคลัง'; END IF;
  IF p_unit IS NOT NULL THEN
    SELECT c.base_quantity INTO v_factor FROM public.inventory_resources r
    JOIN public.inventory_unit_conversions c ON c.resource_id=r.id
    JOIN public.inventory_units u ON u.id=c.unit_id AND u.active
    WHERE c.unit_id=p_unit AND (CASE WHEN p_kind='ingredient' THEN r.ingredient_id ELSE r.product_id END)=p_item;
    IF NOT FOUND THEN RAISE EXCEPTION 'ไม่พบอัตราแปลงหน่วย'; END IF;
  END IF;
  v_change := p_quantity*v_factor * CASE WHEN p_movement IN ('stock_out','waste') THEN -1 ELSE 1 END;
  IF v_change<>trunc(v_change) OR abs(v_change)>1000000000 THEN RAISE EXCEPTION 'จำนวนในหน่วยหลักต้องเป็นจำนวนเต็ม'; END IF;
  IF v_before IS NULL AND p_movement<>'stock_in' THEN RAISE EXCEPTION 'กรุณาเติมสต็อกครั้งแรกก่อน'; END IF;
  v_before := coalesce(v_before,0);
  v_after := v_before+v_change;
  IF v_after<0 OR v_after>2147483647 THEN RAISE EXCEPTION 'ยอดสต็อกไม่เพียงพอหรือเกินขีดจำกัด'; END IF;

  SELECT unit_cost INTO v_cost FROM public.inventory_costs
  WHERE (CASE WHEN p_kind='ingredient' THEN ingredient_id ELSE product_id END)=p_item FOR UPDATE;
  v_movement_cost := v_cost;
  IF p_movement='stock_in' THEN
    IF v_before>0 AND v_cost IS NULL THEN RAISE EXCEPTION 'กรุณาบันทึกต้นทุนต่อหน่วยของยอดเดิมในเมนูการเงินก่อน'; END IF;
    v_movement_cost := round(p_total_cost/v_change,8);
    v_cost := round((v_before*coalesce(v_cost,0)+p_total_cost)/v_after,8);
    IF p_kind='ingredient' THEN
      INSERT INTO public.inventory_costs(ingredient_id,unit_cost) VALUES(p_item,v_cost)
      ON CONFLICT(ingredient_id) DO UPDATE SET unit_cost=excluded.unit_cost,updated_at=now();
    ELSE
      INSERT INTO public.inventory_costs(product_id,unit_cost) VALUES(p_item,v_cost)
      ON CONFLICT(product_id) DO UPDATE SET unit_cost=excluded.unit_cost,updated_at=now();
    END IF;
  ELSIF v_change>0 AND v_cost IS NULL THEN
    RAISE EXCEPTION 'กรุณาบันทึกต้นทุนจริงก่อนปรับเพิ่ม';
  END IF;
  IF p_kind='ingredient' THEN
    UPDATE public.ingredients SET stock_grams=v_after WHERE id=p_item;
  ELSE
    UPDATE public.products SET stock_quantity=v_after WHERE id=p_item;
  END IF;
  INSERT INTO public.stock_movements(ingredient_id,product_id,item_name,movement_type,quantity_change,stock_before,stock_after,unit_cost_328,note,created_by,operation_328)
  VALUES(CASE WHEN p_kind='ingredient' THEN p_item END,CASE WHEN p_kind='product' THEN p_item END,
    v_name,CASE WHEN p_movement='waste' THEN 'stock_out' ELSE p_movement END,v_change,v_before,v_after,v_movement_cost,p_note,auth.uid(),CASE WHEN p_movement='waste' THEN p_movement END);
  PERFORM set_config('mala.stock_lot_328',v_previous,true);
  RETURN jsonb_build_object('stock_before',v_before,'stock_after',v_after,'average_cost',v_cost);
END;
$$;
REVOKE ALL ON FUNCTION public.change_stock_328(text,uuid,numeric,text,uuid,numeric,text,text,date,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.change_stock_328(text,uuid,numeric,text,uuid,numeric,text,text,date,uuid) TO authenticated;

CREATE FUNCTION public.update_inventory_lot_328(p_id uuid,p_code text,p_expires date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
  UPDATE public.inventory_lots_328 SET lot_code=btrim(p_code),expires_on=p_expires WHERE id=p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'ไม่พบล็อต'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.update_inventory_lot_328(uuid,text,date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_inventory_lot_328(uuid,text,date) TO authenticated;

CREATE OR REPLACE FUNCTION public.create_inventory_resource(p_name text, p_type text, p_base_unit_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v uuid;
BEGIN
 IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF p_type IS NULL OR p_type NOT IN ('soup','sauce','seasoning','packaging','other') OR NOT EXISTS(SELECT 1 FROM public.inventory_units WHERE id=p_base_unit_id AND active) THEN RAISE EXCEPTION 'Invalid resource type or unit'; END IF;
 INSERT INTO public.inventory_resources(name,resource_type,base_unit_id,display_unit_id) VALUES(btrim(p_name),p_type,p_base_unit_id,p_base_unit_id) RETURNING id INTO v;
 INSERT INTO public.inventory_unit_conversions(resource_id,unit_id,base_quantity) VALUES(v,p_base_unit_id,1);
 RETURN v;
END $function$;

CREATE FUNCTION public.save_inventory_conversion_328(p_kind text,p_item uuid,p_name text,p_factor numeric)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_resource uuid; v_base_id uuid; v_unit uuid; v_name text; v_base_name text; v_dimension text;
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
  IF p_factor IS NULL OR p_factor<=0 OR p_factor>1000000000 OR round(p_factor,8)=0
    OR char_length(coalesce(btrim(p_name),'')) NOT BETWEEN 1 AND 80 THEN RAISE EXCEPTION 'ตรวจสอบชื่อหน่วยและอัตราแปลง'; END IF;
  IF p_kind='resource' THEN
    SELECT id,base_unit_id INTO v_resource,v_base_id FROM public.inventory_resources
    WHERE id=p_item AND ingredient_id IS NULL AND product_id IS NULL FOR UPDATE;
  ELSIF p_kind IN ('ingredient','product') THEN
    IF p_kind='ingredient' THEN
      SELECT name,'กรัม' INTO v_name,v_base_name FROM public.ingredients WHERE id=p_item FOR UPDATE;
    ELSE
      SELECT name,coalesce(nullif(btrim(unit_name),''),'ชิ้น') INTO v_name,v_base_name FROM public.products WHERE id=p_item FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'ไม่พบสินค้า'; END IF;
    SELECT id,base_unit_id INTO v_resource,v_base_id FROM public.inventory_resources
      WHERE (CASE WHEN p_kind='ingredient' THEN ingredient_id ELSE product_id END)=p_item FOR UPDATE;
    IF NOT FOUND THEN
      INSERT INTO public.inventory_units(name,dimension) VALUES(v_base_name,CASE WHEN p_kind='ingredient' THEN 'mass' ELSE 'custom' END)
        ON CONFLICT(name) DO NOTHING;
      SELECT id INTO v_base_id FROM public.inventory_units WHERE name=v_base_name AND active;
      IF v_base_id IS NULL THEN RAISE EXCEPTION 'หน่วยหลักปิดใช้งาน'; END IF;
      INSERT INTO public.inventory_resources(name,resource_type,ingredient_id,product_id,base_unit_id,display_unit_id)
      VALUES(v_name,p_kind,CASE WHEN p_kind='ingredient' THEN p_item END,CASE WHEN p_kind='product' THEN p_item END,v_base_id,v_base_id)
      RETURNING id INTO v_resource;
      INSERT INTO public.inventory_unit_conversions(resource_id,unit_id,base_quantity) VALUES(v_resource,v_base_id,1);
    END IF;
  END IF;
  IF v_resource IS NULL THEN RAISE EXCEPTION 'ไม่พบรายการในคลัง'; END IF;
  SELECT dimension INTO v_dimension FROM public.inventory_units WHERE id=v_base_id;
  INSERT INTO public.inventory_units(name,dimension) VALUES(btrim(p_name),'custom') ON CONFLICT(name) DO NOTHING;
  SELECT id INTO v_unit FROM public.inventory_units WHERE name=btrim(p_name) AND active
    AND (dimension IN (v_dimension,'custom') OR v_dimension='custom');
  IF v_unit IS NULL OR (v_unit=v_base_id AND p_factor<>1) THEN RAISE EXCEPTION 'หน่วยหลักต้องมีอัตราแปลงเท่ากับหนึ่ง'; END IF;
  INSERT INTO public.inventory_unit_conversions(resource_id,unit_id,base_quantity) VALUES(v_resource,v_unit,round(p_factor,8))
  ON CONFLICT(resource_id,unit_id) DO UPDATE SET base_quantity=excluded.base_quantity;
END;
$$;
REVOKE ALL ON FUNCTION public.save_inventory_conversion_328(text,uuid,text,numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_inventory_conversion_328(text,uuid,text,numeric) TO authenticated;

CREATE FUNCTION public.stock_movement_actor_328()
RETURNS trigger LANGUAGE plpgsql SET search_path=''
AS $$
BEGIN
  IF NEW.created_by IS NULL THEN NEW.created_by := auth.uid(); END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.stock_movement_actor_328() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER stock_movement_actor_328 BEFORE INSERT ON public.stock_movements
FOR EACH ROW EXECUTE FUNCTION public.stock_movement_actor_328();
CREATE TRIGGER resource_movement_actor_328 BEFORE INSERT ON public.inventory_resource_movements
FOR EACH ROW EXECUTE FUNCTION public.stock_movement_actor_328();

CREATE FUNCTION public.inventory_history_328(p_start date,p_end date,p_kind text DEFAULT NULL,p_item uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_start timestamptz; v_end timestamptz;
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
  IF p_start IS NULL OR p_end IS NULL OR p_end<p_start OR p_end-p_start>366 THEN RAISE EXCEPTION 'เลือกช่วงประวัติไม่เกิน 367 วัน'; END IF;
  v_start := p_start::timestamp AT TIME ZONE 'Asia/Bangkok';
  v_end := (p_end+1)::timestamp AT TIME ZONE 'Asia/Bangkok';
  RETURN (
    WITH movements AS (
      SELECT m.id,CASE WHEN m.ingredient_id IS NOT NULL THEN 'ingredient' ELSE 'product' END kind,
        coalesce(m.ingredient_id,m.product_id) item_id,m.item_name name,m.order_id,coalesce(m.operation_328,m.movement_type) movement_type,m.quantity_change,
        m.stock_before,m.stock_after,coalesce(m.unit_cost_328,
          (s.line_unit_costs_327->>coalesce(m.ingredient_id,m.product_id)::text)::numeric) AS unit_cost,
        m.note,m.created_by,m.created_at
      FROM public.stock_movements m LEFT JOIN public.order_cost_snapshots s ON s.order_id=m.order_id
      WHERE m.created_at>=v_start AND m.created_at<v_end AND (p_item IS NULL OR coalesce(m.ingredient_id,m.product_id)=p_item)
      UNION ALL
      SELECT m.id,'resource',m.resource_id,r.name,m.order_id,m.movement_type,m.quantity_change,
        m.stock_before,m.stock_after,m.unit_cost,m.note,m.created_by,m.created_at
      FROM public.inventory_resource_movements m JOIN public.inventory_resources r ON r.id=m.resource_id
      WHERE m.created_at>=v_start AND m.created_at<v_end AND (p_item IS NULL OR m.resource_id=p_item)
    )
    SELECT coalesce(jsonb_agg(to_jsonb(m)||jsonb_build_object(
      'actor',coalesce(nullif(btrim(a.display_name),''),a.username,nullif(pr.cashier_name,''),
        CASE WHEN m.created_by IS NOT NULL THEN m.created_by::text WHEN m.order_id IS NOT NULL THEN 'ระบบออเดอร์' ELSE 'ไม่ระบุ' END),
      'order_number',o.order_number,
      'lots',coalesce((SELECT string_agg(l.lot_code||' ('||x.quantity_change||')',', ' ORDER BY l.lot_code,l.id)
                     FROM public.inventory_lot_allocations_328 x JOIN public.inventory_lots_328 l ON l.id=x.lot_id
                     WHERE x.movement_kind=m.kind AND x.movement_id=m.id),'')
    ) ORDER BY m.created_at DESC,m.id),'[]'::jsonb)
    FROM movements m LEFT JOIN public.admin_users a ON a.user_id=m.created_by
    LEFT JOIN public.pos_receipts pr ON pr.order_id=m.order_id
    LEFT JOIN public.orders o ON o.id=m.order_id
    WHERE p_kind IS NULL OR m.kind=p_kind
  );
END;
$$;
REVOKE ALL ON FUNCTION public.inventory_history_328(date,date,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.inventory_history_328(date,date,text,uuid) TO authenticated;

CREATE FUNCTION public.guard_inventory_resource_archive_328()
RETURNS trigger LANGUAGE plpgsql SET search_path=''
AS $$
BEGIN
  IF OLD.active AND NOT NEW.active AND (
    EXISTS(SELECT 1 FROM public.inventory_usage_rules u WHERE u.resource_id=OLD.id AND u.active)
    OR EXISTS(SELECT 1 FROM public.inventory_recipes r WHERE r.active AND
      (r.output_resource_id=OLD.id OR EXISTS(
        SELECT 1 FROM public.inventory_recipe_parts p WHERE p.recipe_id=r.id AND p.resource_id=OLD.id AND p.active_328)))
  ) THEN RAISE EXCEPTION 'ปิดกฎตัดสต็อกหรือสูตรที่ใช้งานรายการนี้ก่อน'; END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_inventory_resource_archive_328() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_inventory_resource_archive_328 BEFORE UPDATE OF active ON public.inventory_resources
FOR EACH ROW EXECUTE FUNCTION public.guard_inventory_resource_archive_328();

GRANT UPDATE (name,resource_type,active,category_id_328,image_url_328,low_stock_quantity,alert_enabled,display_unit_id)
  ON public.inventory_resources TO authenticated;

CREATE FUNCTION public.link_recipe_catalog_328(p_kind text,p_item uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_resource uuid; v_unit text;
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
  IF p_kind='ingredient' THEN
    v_unit := 'กรัม';
  ELSIF p_kind='product' THEN
    SELECT coalesce(nullif(btrim(unit_name),''),'ชิ้น') INTO v_unit FROM public.products WHERE id=p_item;
  ELSE
    RAISE EXCEPTION 'ไม่พบประเภทวัตถุดิบ';
  END IF;
  SELECT id INTO v_resource FROM public.inventory_resources WHERE
    (CASE WHEN p_kind='ingredient' THEN ingredient_id ELSE product_id END)=p_item;
  IF v_resource IS NOT NULL THEN RETURN v_resource; END IF;
  PERFORM public.save_inventory_conversion_328(p_kind,p_item,v_unit,1);
  SELECT id INTO STRICT v_resource FROM public.inventory_resources WHERE
    (CASE WHEN p_kind='ingredient' THEN ingredient_id ELSE product_id END)=p_item;
  RETURN v_resource;
END;
$$;
REVOKE ALL ON FUNCTION public.link_recipe_catalog_328(text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_recipe_catalog_328(text,uuid) TO authenticated;


CREATE OR REPLACE FUNCTION public.save_inventory_recipe_302(p_recipe_id uuid, p_recipe jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE rid uuid; out_id uuid; part jsonb; q numeric; nm text;
BEGIN
 IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied'; END IF;
 nm:=btrim(p_recipe->>'name'); out_id:=(p_recipe->>'output_resource_id')::uuid; q:=(p_recipe->>'output_quantity')::numeric;
 IF nm IS NULL OR length(nm) NOT BETWEEN 1 AND 200 OR q IS NULL OR q<=0 OR q='NaN'::numeric OR jsonb_typeof(p_recipe->'parts') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid recipe'; END IF;
 IF jsonb_array_length(p_recipe->'parts') NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid parts'; END IF;
 LOCK TABLE public.inventory_recipes,public.inventory_recipe_parts IN ROW EXCLUSIVE MODE;
 IF NOT EXISTS(SELECT 1 FROM public.inventory_resources WHERE id=out_id AND active AND ingredient_id IS NULL AND product_id IS NULL) THEN RAISE EXCEPTION 'Invalid output'; END IF;
 IF p_recipe_id IS NULL THEN INSERT INTO public.inventory_recipes(name,output_resource_id,output_quantity) VALUES(nm,out_id,q) RETURNING id INTO rid;
 ELSE UPDATE public.inventory_recipes SET name=nm,output_resource_id=out_id,output_quantity=q WHERE id=p_recipe_id RETURNING id INTO rid; IF NOT FOUND THEN RAISE EXCEPTION 'Recipe not found'; END IF; END IF;
 UPDATE public.inventory_recipe_parts SET active_328=false WHERE recipe_id=rid;
 FOR part IN SELECT value FROM jsonb_array_elements(p_recipe->'parts') LOOP
 q:=(part->>'base_quantity')::numeric;
 IF q IS NULL OR q<=0 OR q='NaN'::numeric OR (part->>'resource_id')::uuid=out_id OR NOT EXISTS(SELECT 1 FROM public.inventory_resources WHERE id=(part->>'resource_id')::uuid AND active) THEN RAISE EXCEPTION 'Invalid ingredient'; END IF;
 INSERT INTO public.inventory_recipe_parts(recipe_id,resource_id,base_quantity,active_328) VALUES(rid,(part->>'resource_id')::uuid,q,true)
 ON CONFLICT(recipe_id,resource_id) DO UPDATE SET base_quantity=excluded.base_quantity,active_328=true;
 END LOOP;
 RETURN rid;
END; $function$;

CREATE OR REPLACE FUNCTION public.produce_inventory_recipe(p_recipe_id uuid, p_batches numeric DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_recipe record;
    v_part record;
    v_output record;
    v_used numeric;
    v_produced numeric;
    v_total_cost numeric := 0;
    v_before numeric;
    v_after numeric;
    v_average numeric;
    v_part_stock numeric;
    v_part_cost numeric;
    v_part_catalog_id uuid;
BEGIN
    IF auth.uid() IS NULL
       OR public.is_admin() IS DISTINCT FROM true
    THEN
        RAISE EXCEPTION 'Permission denied';
    END IF;

    IF p_batches IS NULL
       OR p_batches <= 0
       OR p_batches > 10000
    THEN
        RAISE EXCEPTION 'Invalid batch quantity';
    END IF;

    LOCK TABLE public.inventory_recipes,
        public.inventory_recipe_parts
        IN SHARE MODE;

    SELECT * INTO v_recipe
    FROM public.inventory_recipes
    WHERE id = p_recipe_id
      AND active = true;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Recipe unavailable';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.inventory_recipe_parts
        WHERE recipe_id = p_recipe_id AND active_328
    ) THEN
        RAISE EXCEPTION 'Recipe has no ingredients';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.inventory_recipe_parts
        WHERE recipe_id = p_recipe_id AND active_328
          AND resource_id = v_recipe.output_resource_id
    ) THEN
        RAISE EXCEPTION 'Circular recipe';
    END IF;

    -- Lock catalog stock in the same order as the order reservation trigger.
    PERFORM i.id FROM public.ingredients i
    WHERE i.id IN (SELECT r.ingredient_id FROM public.inventory_recipe_parts p
      JOIN public.inventory_resources r ON r.id=p.resource_id WHERE p.recipe_id=p_recipe_id AND p.active_328)
    ORDER BY i.id FOR UPDATE;
    PERFORM i.id FROM public.products i
    WHERE i.id IN (SELECT r.product_id FROM public.inventory_recipe_parts p
      JOIN public.inventory_resources r ON r.id=p.resource_id WHERE p.recipe_id=p_recipe_id AND p.active_328)
    ORDER BY i.id FOR UPDATE;

    PERFORM r.id
    FROM public.inventory_resources r
    WHERE r.id = v_recipe.output_resource_id
       OR r.id IN (
           SELECT resource_id
           FROM public.inventory_recipe_parts
           WHERE recipe_id = p_recipe_id AND active_328
       )
    ORDER BY r.id
    FOR UPDATE;

    SELECT * INTO v_output
    FROM public.inventory_resources
    WHERE id = v_recipe.output_resource_id;

    IF v_output.active IS DISTINCT FROM true
       OR v_output.ingredient_id IS NOT NULL
       OR v_output.product_id IS NOT NULL
    THEN
        RAISE EXCEPTION 'Invalid output resource';
    END IF;

    FOR v_part IN
        SELECT r.*, p.base_quantity AS recipe_quantity
        FROM public.inventory_recipe_parts p
        JOIN public.inventory_resources r
          ON r.id = p.resource_id
        WHERE p.recipe_id = p_recipe_id AND p.active_328
        ORDER BY r.id
    LOOP
        v_used := round(
            v_part.recipe_quantity * p_batches, 8
        );

        v_part_catalog_id := coalesce(v_part.ingredient_id,v_part.product_id);
        v_part_stock := v_part.stock_quantity;
        v_part_cost := v_part.cost_per_base_unit;
        IF v_part.ingredient_id IS NOT NULL THEN
          SELECT stock_grams INTO v_part_stock FROM public.ingredients WHERE id=v_part.ingredient_id;
          SELECT unit_cost INTO v_part_cost FROM public.inventory_costs WHERE ingredient_id=v_part.ingredient_id;
        ELSIF v_part.product_id IS NOT NULL THEN
          SELECT stock_quantity INTO v_part_stock FROM public.products WHERE id=v_part.product_id;
          SELECT unit_cost INTO v_part_cost FROM public.inventory_costs WHERE product_id=v_part.product_id;
        END IF;

        IF v_used <= 0 OR v_part.active IS DISTINCT FROM true
          OR v_part_stock IS NULL OR v_part_stock < v_used OR v_part_cost IS NULL
          OR (v_part_catalog_id IS NOT NULL AND v_used<>trunc(v_used)) THEN
          RAISE EXCEPTION 'Stock or cost unavailable: %', v_part.name;
        END IF;

        v_total_cost := v_total_cost + v_used*v_part_cost;
        IF v_part_catalog_id IS NULL THEN
          UPDATE public.inventory_resources SET stock_quantity=v_part_stock-v_used WHERE id=v_part.id;
          INSERT INTO public.inventory_resource_movements(resource_id,movement_type,quantity_change,stock_before,stock_after,unit_cost,note)
          VALUES(v_part.id,'production_out',-v_used,v_part_stock,v_part_stock-v_used,v_part_cost,v_recipe.name);
        ELSE
          IF v_part.ingredient_id IS NOT NULL THEN
            UPDATE public.ingredients SET stock_grams=v_part_stock-v_used WHERE id=v_part.ingredient_id;
          ELSE
            UPDATE public.products SET stock_quantity=v_part_stock-v_used WHERE id=v_part.product_id;
          END IF;
          INSERT INTO public.stock_movements(ingredient_id,product_id,item_name,movement_type,quantity_change,stock_before,stock_after,unit_cost_328,note,operation_328)
          VALUES(v_part.ingredient_id,v_part.product_id,v_part.name,'stock_out',-v_used,v_part_stock,v_part_stock-v_used,v_part_cost,v_recipe.name,'production_out');
        END IF;
    END LOOP;

    v_produced := round(
        v_recipe.output_quantity * p_batches, 8
    );

    IF v_produced <= 0 THEN
        RAISE EXCEPTION 'Invalid output quantity';
    END IF;

    v_before := COALESCE(v_output.stock_quantity, 0);
    v_after := v_before + v_produced;

    IF v_before > 0
       AND v_output.cost_per_base_unit IS NULL
    THEN
        RAISE EXCEPTION 'Existing output cost missing';
    END IF;

    v_average := round(
        (
            v_before * COALESCE(
                v_output.cost_per_base_unit, 0
            ) + v_total_cost
        ) / v_after, 8
    );

    UPDATE public.inventory_resources
    SET stock_quantity = v_after,
        cost_per_base_unit = v_average
    WHERE id = v_output.id;

    INSERT INTO public.inventory_resource_movements (
        resource_id, movement_type,
        quantity_change, stock_before,
        stock_after, unit_cost, note
    )
    VALUES (
        v_output.id, 'production_in',
        v_produced, v_before, v_after,
        round(v_total_cost / v_produced, 8),
        v_recipe.name
    );

    RETURN jsonb_build_object(
        'success', true,
        'produced_quantity', v_produced,
        'production_cost', v_total_cost,
        'stock_after', v_after,
        'average_cost', v_average
    );
END;
$function$;

CREATE FUNCTION public.produce_inventory_lot_328(p_recipe uuid,p_batches numeric,p_lot_code text DEFAULT NULL,p_expires date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_resource uuid; v_result jsonb; v_code text:=nullif(btrim(p_lot_code),'');
v_previous text:=coalesce(current_setting('mala.stock_lot_328',true),'');
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
  IF (p_expires IS NOT NULL AND v_code IS NULL) OR char_length(coalesce(v_code,''))>100 THEN
    RAISE EXCEPTION 'ระบุเลขล็อตเมื่อใส่วันหมดอายุ';
  END IF;
  LOCK TABLE public.inventory_recipes, public.inventory_recipe_parts IN SHARE MODE;
  SELECT output_resource_id INTO STRICT v_resource FROM public.inventory_recipes WHERE id=p_recipe;
  PERFORM set_config('mala.stock_lot_328',jsonb_build_object('item_kind','resource','item_id',v_resource,'code',v_code,'expires',p_expires)::text,true);
  v_result := public.produce_inventory_recipe(p_recipe,p_batches);
  PERFORM set_config('mala.stock_lot_328',v_previous,true);
  RETURN v_result;
END;
$$;
REVOKE ALL ON FUNCTION public.produce_inventory_lot_328(uuid,numeric,text,date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.produce_inventory_lot_328(uuid,numeric,text,date) TO authenticated;

CREATE FUNCTION public.guard_duplicate_inventory_rule_328()
RETURNS trigger LANGUAGE plpgsql SET search_path=''
AS $$
BEGIN
  IF NOT NEW.active THEN RETURN NEW; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.resource_id::text||':'||NEW.usage_type,328));
  IF EXISTS(
    SELECT 1 FROM public.inventory_usage_rules r
    WHERE r.id<>NEW.id AND r.active AND r.resource_id=NEW.resource_id AND r.usage_type=NEW.usage_type
      AND r.soup_id IS NOT DISTINCT FROM NEW.soup_id
      AND r.sauce_recipe_id IS NOT DISTINCT FROM NEW.sauce_recipe_id
      AND r.sauce_ingredient_id IS NOT DISTINCT FROM NEW.sauce_ingredient_id
      AND r.product_id IS NOT DISTINCT FROM NEW.product_id
  ) THEN
    RAISE EXCEPTION 'มีกฎตัดสต็อกที่เปิดใช้งานสำหรับเมนูนี้อยู่แล้ว';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_duplicate_inventory_rule_328() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_duplicate_inventory_rule_328 BEFORE INSERT OR UPDATE ON public.inventory_usage_rules
FOR EACH ROW EXECUTE FUNCTION public.guard_duplicate_inventory_rule_328();
