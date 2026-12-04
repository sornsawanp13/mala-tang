alter table public.promotions add constraint promotions_discount_value_or_weight_offer
check (discount_value > 0 or (discount_value = 0 and offer_price_per_100g is not null and promotion_type = 'minimum_weight' and discount_type='fixed'));
alter table public.promotions drop constraint promotions_discount_value_check;
