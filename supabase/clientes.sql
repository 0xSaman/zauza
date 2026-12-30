-- Zauza: clientes, pedidos e lista de avisos. Rode depois do schema.sql. Pode ser executado mais de uma vez.
-- Visitantes não leem nem gravam nestas tabelas: só usam as funções fazer_pedido e entrar_lista.

create table if not exists public.clientes (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  telefone text not null unique check (telefone ~ '^55[0-9]{10,11}$'),
  endereco jsonb,
  aceita_avisos boolean not null default false,
  aceite_em timestamptz,
  ultimo_pedido_em timestamptz,
  criado_em timestamptz not null default now()
);

create table if not exists public.pedidos (
  id bigint generated always as identity (start with 101) primary key,
  cliente_id uuid references public.clientes (id) on delete set null,
  nome text not null,
  telefone text not null,
  entrega boolean not null,
  endereco jsonb,
  itens jsonb not null,
  total numeric(10,2) not null default 0,
  a_consultar boolean not null default false,
  observacao text not null default '',
  status text not null default 'novo' check (status in ('novo','preparo','concluido','cancelado')),
  criado_em timestamptz not null default now()
);
create index if not exists pedidos_cliente on public.pedidos (cliente_id);
create index if not exists pedidos_telefone_data on public.pedidos (telefone, criado_em);
create index if not exists pedidos_data on public.pedidos (criado_em desc);

alter table public.clientes enable row level security;
alter table public.pedidos enable row level security;
revoke all on public.clientes, public.pedidos from anon, authenticated;
grant select, delete on public.clientes, public.pedidos to authenticated;
grant update (aceita_avisos, aceite_em) on public.clientes to authenticated;
grant update (status, nome, telefone, endereco, observacao) on public.pedidos to authenticated;

drop policy if exists "admin ve clientes" on public.clientes;
drop policy if exists "admin edita clientes" on public.clientes;
drop policy if exists "admin apaga clientes" on public.clientes;
drop policy if exists "admin ve pedidos" on public.pedidos;
drop policy if exists "admin edita pedidos" on public.pedidos;
drop policy if exists "admin apaga pedidos" on public.pedidos;
create policy "admin ve clientes" on public.clientes for select to authenticated using ((select private.eh_admin()));
create policy "admin edita clientes" on public.clientes for update to authenticated using ((select private.eh_admin())) with check ((select private.eh_admin()));
create policy "admin apaga clientes" on public.clientes for delete to authenticated using ((select private.eh_admin()));
create policy "admin ve pedidos" on public.pedidos for select to authenticated using ((select private.eh_admin()));
create policy "admin edita pedidos" on public.pedidos for update to authenticated using ((select private.eh_admin())) with check ((select private.eh_admin()));
create policy "admin apaga pedidos" on public.pedidos for delete to authenticated using ((select private.eh_admin()));

-- Ao excluir um cliente, os dados pessoais saem também dos pedidos dele. Itens e valores ficam.
create or replace function private.anonimizar_pedidos() returns trigger
language plpgsql set search_path = '' as $$
begin
  update public.pedidos set nome = 'Cliente excluído', telefone = '', endereco = null, observacao = '' where cliente_id = old.id;
  return old;
end $$;
revoke all on function private.anonimizar_pedidos() from public;
drop trigger if exists anonimizar on public.clientes;
create trigger anonimizar before delete on public.clientes for each row execute function private.anonimizar_pedidos();

create or replace function private.limpa(t text, n int) returns text
language sql immutable set search_path = '' as $$ select left(btrim(regexp_replace(coalesce(t, ''), '\s+', ' ', 'g')), n) $$;

-- Aceita (49) 99999-9999, +55 49..., etc. Devolve 55 + DDD + número, ou null.
create or replace function private.fone(t text) returns text
language plpgsql immutable set search_path = '' as $$
declare d text := regexp_replace(coalesce(t, ''), '\D', '', 'g');
begin
  if length(d) in (12, 13) and left(d, 2) = '55' then d := substr(d, 3); end if;
  if d ~ '^[1-9][1-9]([2-5][0-9]{7}|9[0-9]{8})$' then return '55' || d; end if;
  return null;
end $$;

create or replace function public.fazer_pedido(dados jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_nome text; v_fone text; v_ent boolean; v_end jsonb; v_itens jsonb; v_total numeric; v_cons boolean;
  v_pedidos int; v_achados int; v_aceita boolean; v_cli uuid; v_num bigint;
begin
  if dados is null or jsonb_typeof(dados) <> 'object' or length(dados::text) > 8000 then raise exception 'dados_invalidos'; end if;
  v_nome := private.limpa(dados->>'nome', 80);
  v_fone := private.fone(dados->>'telefone');
  if length(v_nome) < 2 then raise exception 'nome_invalido'; end if;
  if v_fone is null then raise exception 'telefone_invalido'; end if;

  v_ent := coalesce((dados->>'entrega')::boolean, true);
  if v_ent then
    v_end := jsonb_build_object(
      'cep', left(regexp_replace(coalesce(dados#>>'{endereco,cep}', ''), '\D', '', 'g'), 8),
      'rua', private.limpa(dados#>>'{endereco,rua}', 120), 'numero', private.limpa(dados#>>'{endereco,numero}', 15),
      'complemento', private.limpa(dados#>>'{endereco,complemento}', 80), 'bairro', private.limpa(dados#>>'{endereco,bairro}', 80),
      'cidade', private.limpa(dados#>>'{endereco,cidade}', 80), 'uf', upper(private.limpa(dados#>>'{endereco,uf}', 2)),
      'referencia', private.limpa(dados#>>'{endereco,referencia}', 160));
    if '' in (v_end->>'rua', v_end->>'numero', v_end->>'bairro', v_end->>'cidade') then raise exception 'endereco_invalido'; end if;
  end if;

  if jsonb_typeof(dados->'itens') is distinct from 'array' or jsonb_array_length(dados->'itens') not between 1 and 50 then raise exception 'itens_invalidos'; end if;
  -- Título e preço vêm sempre da tabela de produtos, nunca do navegador.
  with ped as (
    select (i->>'id')::uuid as id, sum((i->>'qtd')::int)::int as qtd from jsonb_array_elements(dados->'itens') i group by 1
  )
  select count(*), count(p.id), jsonb_agg(jsonb_build_object('titulo', p.titulo, 'qtd', ped.qtd, 'preco', p.preco) order by p.ordem, p.criado_em),
         coalesce(sum(p.preco * ped.qtd), 0), coalesce(bool_or(p.preco is null), false)
    into v_pedidos, v_achados, v_itens, v_total, v_cons
    from ped left join public.produtos p on p.id = ped.id and p.visivel and ped.qtd between 1 and 99;
  if v_achados <> v_pedidos then raise exception 'produto_indisponivel'; end if;

  -- Freio contra abuso
  if (select count(*) from public.pedidos where telefone = v_fone and criado_em > now() - interval '1 hour') >= 5
     or (select count(*) from public.pedidos where criado_em > now() - interval '1 hour') >= 100 then raise exception 'muitos_pedidos'; end if;

  v_aceita := coalesce((dados->>'aceita_avisos')::boolean, false);
  insert into public.clientes as c (nome, telefone, endereco, aceita_avisos, aceite_em, ultimo_pedido_em)
  values (v_nome, v_fone, v_end, v_aceita, case when v_aceita then now() end, now())
  on conflict (telefone) do update set
    nome = excluded.nome, endereco = coalesce(excluded.endereco, c.endereco), ultimo_pedido_em = now(),
    aceita_avisos = c.aceita_avisos or excluded.aceita_avisos,
    aceite_em = case when excluded.aceita_avisos and not c.aceita_avisos then now() else c.aceite_em end
  returning id into v_cli;

  insert into public.pedidos (cliente_id, nome, telefone, entrega, endereco, itens, total, a_consultar, observacao)
  values (v_cli, v_nome, v_fone, v_ent, v_end, v_itens, v_total, v_cons, private.limpa(dados->>'observacao', 500))
  returning id into v_num;
  return jsonb_build_object('numero', v_num, 'itens', v_itens, 'total', v_total, 'a_consultar', v_cons);
end $$;

create or replace function public.entrar_lista(nome text, telefone text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_nome text := private.limpa(entrar_lista.nome, 80); v_fone text := private.fone(entrar_lista.telefone);
begin
  if length(v_nome) < 2 then raise exception 'nome_invalido'; end if;
  if v_fone is null then raise exception 'telefone_invalido'; end if;
  if (select count(*) from public.clientes c where c.criado_em > now() - interval '1 hour') >= 100 then raise exception 'muitos_pedidos'; end if;
  insert into public.clientes as c (nome, telefone, aceita_avisos, aceite_em) values (v_nome, v_fone, true, now())
  on conflict on constraint clientes_telefone_key do update set aceita_avisos = true,
    aceite_em = case when c.aceita_avisos then c.aceite_em else now() end;
end $$;

revoke all on function private.limpa(text, int), private.fone(text) from public;
revoke all on function public.fazer_pedido(jsonb), public.entrar_lista(text, text) from public;
grant execute on function public.fazer_pedido(jsonb), public.entrar_lista(text, text) to anon, authenticated;
