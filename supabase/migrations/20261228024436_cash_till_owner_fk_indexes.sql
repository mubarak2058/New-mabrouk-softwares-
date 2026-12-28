-- Supporting indexes for the user foreign keys on cashier till records.
CREATE INDEX IF NOT EXISTS cash_sessions_opened_by_fk_idx ON public.cash_sessions(opened_by);
CREATE INDEX IF NOT EXISTS cash_sessions_closed_by_fk_idx ON public.cash_sessions(closed_by);
CREATE INDEX IF NOT EXISTS cash_movements_created_by_fk_idx ON public.cash_movements(created_by);
