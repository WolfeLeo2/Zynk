-- Anyone signed in could make themselves Owner, move to another shop, or add a
-- second profile. Now they change only their own details. Rights change through
-- the server functions.
--
-- Before running, check that this returns nothing. The unique rule fails if not:
--   SELECT user_id, count(*) FROM public.profiles GROUP BY 1 HAVING count(*) > 1;

-- Accounts are made by handle_new_user and create-staff-user, never by the app.
DROP POLICY IF EXISTS profiles_insert_own ON public.profiles;
DROP POLICY IF EXISTS profiles_delete_own ON public.profiles;

ALTER TABLE public.profiles ADD CONSTRAINT profiles_user_id_key UNIQUE (user_id);
DROP INDEX IF EXISTS public.idx_profiles_user_id;

-- Puts forbidden columns back instead of refusing. Older apps send staff edits
-- directly, and try a refused change again forever.
CREATE FUNCTION public.keep_profile_rights() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
  sent public.profiles := NEW;
BEGIN
  -- Server functions run as another role and may change everything.
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;
  -- Start from the old row, so a column added later is protected too.
  NEW := OLD;
  NEW.display_name := sent.display_name;
  NEW.profile_picture_url := sent.profile_picture_url;
  NEW.phone := sent.phone;
  NEW.address := sent.address;
  NEW.updated_at := sent.updated_at;
  RETURN NEW;
END;
$$;

CREATE TRIGGER keep_profile_rights BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.keep_profile_rights();
