-- GoTrue can persist privileged provisioning metadata after inserting the user.
create trigger provision_shop_staff_on_metadata
after update of raw_app_meta_data on auth.users for each row
when (not coalesce(old.raw_app_meta_data ? 'shop_staff', false)
      and new.raw_app_meta_data ? 'shop_staff')
execute function public.provision_shop_staff();
