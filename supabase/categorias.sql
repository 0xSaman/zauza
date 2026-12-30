-- Zauza: categorias de produtos. Rode depois do schema.sql. Pode ser executado mais de uma vez.

create table if not exists public.categorias (
  id uuid primary key default gen_random_uuid(),
  nome text not null unique check (nome = btrim(nome) and char_length(nome) between 1 and 40 and lower(nome) <> 'todos'),
  ordem integer not null default 1000,
  criado_em timestamptz not null default now()
);
create unique index if not exists categorias_nome_igual on public.categorias (lower(nome));
alter table public.categorias enable row level security;
revoke all on public.categorias from anon, authenticated;
grant select on public.categorias to anon, authenticated;
grant insert, update, delete on public.categorias to authenticated;

drop policy if exists "todos leem categorias" on public.categorias;
drop policy if exists "admin cria categorias" on public.categorias;
drop policy if exists "admin edita categorias" on public.categorias;
drop policy if exists "admin apaga categorias" on public.categorias;
create policy "todos leem categorias" on public.categorias for select to anon, authenticated using (true);
create policy "admin cria categorias" on public.categorias for insert to authenticated with check ((select private.eh_admin()));
create policy "admin edita categorias" on public.categorias for update to authenticated using ((select private.eh_admin())) with check ((select private.eh_admin()));
create policy "admin apaga categorias" on public.categorias for delete to authenticated using ((select private.eh_admin()));

-- Aproveita as categorias que já estavam nos produtos, na ordem em que aparecem no site.
alter table public.produtos alter column categoria drop not null, alter column categoria drop default;
update public.produtos set categoria = nullif(btrim(categoria), '') where categoria is distinct from nullif(btrim(categoria), '');
insert into public.categorias (nome, ordem)
select min(categoria), min(ordem) from public.produtos where categoria is not null group by lower(categoria)
on conflict do nothing;
update public.produtos p set categoria = c.nome from public.categorias c where lower(c.nome) = lower(p.categoria) and c.nome <> p.categoria;

-- Renomear a categoria muda nos produtos; excluir deixa os produtos sem categoria.
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'produtos_categoria_fk') then
    alter table public.produtos add constraint produtos_categoria_fk
      foreign key (categoria) references public.categorias (nome) on update cascade on delete set null;
  end if;
end $$;
create index if not exists produtos_categoria on public.produtos (categoria);

-- Cria ou edita a categoria e associa os produtos marcados, tudo de uma vez. Valem as regras de quem chama.
create or replace function public.salvar_categoria(p_id uuid, p_nome text, p_produtos uuid[]) returns uuid
language plpgsql security invoker set search_path = '' as $$
declare v_nome text := btrim(regexp_replace(coalesce(p_nome, ''), '\s+', ' ', 'g')); v_id uuid;
begin
  if p_id is null then
    insert into public.categorias (nome, ordem) values (v_nome, (select coalesce(max(ordem), 0) + 10 from public.categorias)) returning id into v_id;
  else
    update public.categorias set nome = v_nome where id = p_id returning id into v_id;
    if v_id is null then raise exception 'nao_encontrada'; end if;
  end if;
  update public.produtos set categoria = null where categoria = v_nome and not (id = any (coalesce(p_produtos, '{}')));
  update public.produtos set categoria = v_nome where id = any (coalesce(p_produtos, '{}')) and categoria is distinct from v_nome;
  return v_id;
end $$;

create or replace function public.ordenar_categorias(p_ids uuid[]) returns void
language sql security invoker set search_path = '' as $$
  update public.categorias c set ordem = o.n * 10 from unnest(p_ids) with ordinality as o (id, n) where c.id = o.id;
$$;
revoke all on function public.salvar_categoria(uuid, text, uuid[]), public.ordenar_categorias(uuid[]) from public, anon;
grant execute on function public.salvar_categoria(uuid, text, uuid[]), public.ordenar_categorias(uuid[]) to authenticated;
