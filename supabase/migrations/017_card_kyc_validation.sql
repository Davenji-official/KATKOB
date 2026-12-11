
-- KATKOB 013
-- Validation des champs obligatoires du dossier KYC carte.
-- Ne supprime aucune donnée et ne modifie aucun statut existant.

CREATE OR REPLACE FUNCTION public.save_card_kyc_profile(
  p_id_type text,
  p_id_number text,
  p_line1 text,
  p_city text,
  p_state text,
  p_postal text,
  p_occupation text,
  p_employment text,
  p_purpose text,
  p_salary text,
  p_volume text,
  p_birth_place text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  uid uuid := auth.uid();
  pf profiles;
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED';
  END IF;

  SELECT *
  INTO pf
  FROM profiles
  WHERE id = uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'PROFILE_NOT_FOUND';
  END IF;

  IF pf.kyc_status <> 'verifie' OR pf.kyc_level < 1 THEN
    RAISE EXCEPTION 'KYC_REQUIRED';
  END IF;

  IF pf.phone IS NULL OR pf.birth_date IS NULL THEN
    RAISE EXCEPTION 'PROFILE_INCOMPLETE';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM card_kyc_profiles
    WHERE user_id = uid
      AND provider_status IN ('en_cours', 'approuve')
  ) THEN
    RAISE EXCEPTION 'CARD_KYC_LOCKED';
  END IF;

  IF p_id_type NOT IN (
    'national_id',
    'passport',
    'drivers_license',
    'voters_card'
  ) THEN
    RAISE EXCEPTION 'INVALID_ID_TYPE';
  END IF;

  IF
    COALESCE(TRIM(p_id_number), '') = ''
    OR COALESCE(TRIM(p_line1), '') = ''
    OR COALESCE(TRIM(p_city), '') = ''
    OR COALESCE(TRIM(p_state), '') = ''
    OR COALESCE(TRIM(p_postal), '') = ''
    OR COALESCE(TRIM(p_occupation), '') = ''
    OR COALESCE(TRIM(p_employment), '') = ''
    OR COALESCE(TRIM(p_purpose), '') = ''
    OR COALESCE(TRIM(p_salary), '') = ''
    OR COALESCE(TRIM(p_volume), '') = ''
    OR COALESCE(TRIM(p_birth_place), '') = ''
  THEN
    RAISE EXCEPTION 'CARD_KYC_REQUIRED_FIELDS_MISSING';
  END IF;

  INSERT INTO card_kyc_profiles (
    user_id,
    id_type,
    id_number,
    line1,
    city,
    state,
    postal_code,
    occupation,
    employment_status,
    account_purpose,
    annual_salary,
    expected_monthly_volume,
    place_of_birth,
    provider_status,
    error,
    updated_at
  )
  VALUES (
    uid,
    p_id_type,
    TRIM(p_id_number),
    TRIM(p_line1),
    TRIM(p_city),
    TRIM(p_state),
    TRIM(p_postal),
    TRIM(p_occupation),
    TRIM(p_employment),
    TRIM(p_purpose),
    TRIM(p_salary),
    TRIM(p_volume),
    TRIM(p_birth_place),
    'non_soumis',
    NULL,
    NOW()
  )
  ON CONFLICT (user_id)
  DO UPDATE SET
    id_type = EXCLUDED.id_type,
    id_number = EXCLUDED.id_number,
    line1 = EXCLUDED.line1,
    city = EXCLUDED.city,
    state = EXCLUDED.state,
    postal_code = EXCLUDED.postal_code,
    occupation = EXCLUDED.occupation,
    employment_status = EXCLUDED.employment_status,
    account_purpose = EXCLUDED.account_purpose,
    annual_salary = EXCLUDED.annual_salary,
    expected_monthly_volume = EXCLUDED.expected_monthly_volume,
    place_of_birth = EXCLUDED.place_of_birth,
    provider_status = 'non_soumis',
    error = NULL,
    updated_at = NOW();

END;
$$;

REVOKE ALL ON FUNCTION public.save_card_kyc_profile(
  text,text,text,text,text,text,
  text,text,text,text,text,text
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.save_card_kyc_profile(
  text,text,text,text,text,text,
  text,text,text,text,text,text
) TO authenticated;
