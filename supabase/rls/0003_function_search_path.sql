-- 0003_function_search_path.sql — applied manually to production (Security Advisor: "Function Search Path Mutable").
alter function public.app_role_rank(text)                    set search_path = public;
alter function public.update_modified_column()               set search_path = public;
alter function public.set_current_timestamp_updated_at()     set search_path = public;
alter function public.set_updated_at()                       set search_path = public;
alter function public.enforce_sca_staff_update()             set search_path = public;
