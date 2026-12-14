-- ==============================================================================
-- LUXPRYME STOCK - MIGRAÇÃO INCREMENTAL SEGURA (SEM APAGAR DADOS)
-- Funcionalidades:
--   1. Divisão de quantidade por categoria no mesmo item (products.category_quantities)
--   2. Grupos de Placas / Itens N:N com suporte a PCIs compartilhadas
--      (product_groups e product_group_items)
--   3. Rastreabilidade de categoria alvo no histórico (stock_movements.target_category_name)
--
-- Execute este script no menu "SQL Editor" do seu painel do Supabase.
-- Pode ser executado mais de uma vez com segurança (idempotente).
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 1. Nova coluna JSONB para divisão de estoque por categoria em products
ALTER TABLE public.products
    ADD COLUMN IF NOT EXISTS category_quantities JSONB NOT NULL DEFAULT '{}'::jsonb;

-- 2. Nova tabela de Grupos de Placas / Itens
CREATE TABLE IF NOT EXISTS public.product_groups (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name TEXT NOT NULL UNIQUE,
    description TEXT,
    master_category TEXT NOT NULL DEFAULT 'eletronica',
    color TEXT NOT NULL DEFAULT '#2563EB',
    min_quantity DOUBLE PRECISION NOT NULL DEFAULT 0,
    suggested_purchase_quantity DOUBLE PRECISION NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Migração Segura: adiciona estoque mínimo e quantidade sugerida de compra caso a tabela já exista
ALTER TABLE public.product_groups
    ADD COLUMN IF NOT EXISTS min_quantity DOUBLE PRECISION NOT NULL DEFAULT 0;
ALTER TABLE public.product_groups
    ADD COLUMN IF NOT EXISTS suggested_purchase_quantity DOUBLE PRECISION NOT NULL DEFAULT 0;

-- 3. Tabela ponte Muitos-para-Muitos (N:N) entre Grupos e Produtos
-- Permite que uma mesma PCI virgem pertença a múltiplos grupos ao mesmo tempo
CREATE TABLE IF NOT EXISTS public.product_group_items (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    group_id UUID NOT NULL REFERENCES public.product_groups(id) ON DELETE CASCADE,
    product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
    stage_label TEXT,
    category_key TEXT NOT NULL DEFAULT '',
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Migração Segura: suporta vincular categorias específicas de um item dividido a grupos diferentes
-- e marcar itens do grupo para ficarem fora dos Relatórios de Necessidade
ALTER TABLE public.product_group_items
    ADD COLUMN IF NOT EXISTS category_key TEXT NOT NULL DEFAULT '';
ALTER TABLE public.product_group_items
    ADD COLUMN IF NOT EXISTS exclude_from_need_report BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.product_group_items
    DROP CONSTRAINT IF EXISTS unique_group_product;
CREATE UNIQUE INDEX IF NOT EXISTS unique_group_product_category
    ON public.product_group_items (group_id, product_id, category_key);

CREATE INDEX IF NOT EXISTS idx_product_group_items_group_id
    ON public.product_group_items (group_id);
CREATE INDEX IF NOT EXISTS idx_product_group_items_product_id
    ON public.product_group_items (product_id);

-- 4. Rastreabilidade de categoria específica no histórico de movimentações
ALTER TABLE public.stock_movements
    ADD COLUMN IF NOT EXISTS target_category_name TEXT;

-- 5. Trigger updated_at para product_groups
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = timezone('utc'::text, now());
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_product_groups_updated_at ON public.product_groups;
CREATE TRIGGER trigger_product_groups_updated_at
    BEFORE UPDATE ON public.product_groups
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_updated_at();

-- 6. Habilitar RLS e Políticas de Acesso (mesmo padrão do restante do sistema)
ALTER TABLE public.product_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_group_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Permitir acesso geral a product_groups" ON public.product_groups;
CREATE POLICY "Permitir acesso geral a product_groups"
    ON public.product_groups
    FOR ALL TO authenticated, anon
    USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "Permitir acesso geral a product_group_items" ON public.product_group_items;
CREATE POLICY "Permitir acesso geral a product_group_items"
    ON public.product_group_items
    FOR ALL TO authenticated, anon
    USING (true) WITH CHECK (true);

-- 7. Habilitar Realtime para sincronização instantânea entre Windows, Web e Android
DO $$
BEGIN
    BEGIN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.product_groups;
    EXCEPTION WHEN duplicate_object THEN
    END;

    BEGIN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.product_group_items;
    EXCEPTION WHEN duplicate_object THEN
    END;
END $$;
