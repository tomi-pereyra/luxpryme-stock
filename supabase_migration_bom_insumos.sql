-- ==============================================================================
-- LUXPRYME STOCK - MIGRAÇÃO INCREMENTAL SEGURA (INSUMOS / LISTA DE MATERIAIS)
-- Funcionalidade:
--   Permite associar opcionalmente outros itens do estoque como insumos
--   (Bill of Materials / Receita informativa) de qualquer produto e gerar
--   relatórios consolidados de insumos necessários para montagem.
--
-- Execute este script no menu "SQL Editor" do seu painel do Supabase.
-- Seguro para reexecutar (idempotente, sem TRUNCATE).
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

CREATE TABLE IF NOT EXISTS public.product_bom_items (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    parent_product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
    component_product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
    quantity_per_unit DOUBLE PRECISION NOT NULL DEFAULT 1,
    notes TEXT,
    sort_order INTEGER NOT NULL DEFAULT 0,
    substitute_product_ids TEXT[] NOT NULL DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT check_bom_qty_positive CHECK (quantity_per_unit > 0),
    CONSTRAINT check_bom_not_self CHECK (parent_product_id <> component_product_id),
    CONSTRAINT unique_parent_component UNIQUE (parent_product_id, component_product_id)
);

-- Garante a coluna em bancos que já possuíam product_bom_items antes da v2.0.0
ALTER TABLE public.product_bom_items
    ADD COLUMN IF NOT EXISTS substitute_product_ids TEXT[] NOT NULL DEFAULT '{}';

CREATE INDEX IF NOT EXISTS idx_product_bom_items_parent_id
    ON public.product_bom_items (parent_product_id);
CREATE INDEX IF NOT EXISTS idx_product_bom_items_component_id
    ON public.product_bom_items (component_product_id);

-- Habilitar RLS e política de acesso (mesmo padrão das outras tabelas)
ALTER TABLE public.product_bom_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Permitir acesso geral a product_bom_items" ON public.product_bom_items;
CREATE POLICY "Permitir acesso geral a product_bom_items"
    ON public.product_bom_items
    FOR ALL TO authenticated, anon
    USING (true) WITH CHECK (true);

-- Habilitar Realtime para sincronização instantânea entre Windows, Web e Android
DO $$
BEGIN
    BEGIN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.product_bom_items;
    EXCEPTION WHEN duplicate_object THEN
    END;
END $$;

-- ==============================================================================
-- INSUMOS SUBSTITUTOS (RELATÓRIO DE NECESSIDADE)
-- Permite vincular 1 ou mais insumos substitutos para cada insumo principal.
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.product_substitutes (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    primary_product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
    substitute_product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
    priority INTEGER NOT NULL DEFAULT 0,
    notes TEXT,
    created_at TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT check_sub_not_self CHECK (primary_product_id <> substitute_product_id),
    CONSTRAINT unique_primary_substitute UNIQUE (primary_product_id, substitute_product_id)
);

CREATE INDEX IF NOT EXISTS idx_product_substitutes_primary_id
    ON public.product_substitutes (primary_product_id);
CREATE INDEX IF NOT EXISTS idx_product_substitutes_sub_id
    ON public.product_substitutes (substitute_product_id);

ALTER TABLE public.product_substitutes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Permitir acesso geral a product_substitutes" ON public.product_substitutes;
CREATE POLICY "Permitir acesso geral a product_substitutes"
    ON public.product_substitutes
    FOR ALL TO authenticated, anon
    USING (true) WITH CHECK (true);

DO $$
BEGIN
    BEGIN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.product_substitutes;
    EXCEPTION WHEN duplicate_object THEN
    END;
END $$;
