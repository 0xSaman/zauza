-- Zauza: Pix, taxa de entrega e aviso automático de pedido novo.
-- Rode por último (depois de schema, categorias e clientes). Se rodar clientes.sql de novo, rode este de novo também.

create extension if not exists pg_net;

-- Uma linha só, com os ajustes da loja. Só o administrador lê e altera, pelo painel.
create table if not exists public.ajustes (
  id boolean primary key default true check (id),
  pix_chave text check (pix_chave ~ '^([0-9]{11}|[0-9]{14}|\+55[0-9]{10,11}|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+)$' and char_length(pix_chave) <= 77),
  pix_nome text check (char_length(btrim(pix_nome)) between 1 and 25),
  pix_cidade text check (char_length(btrim(pix_cidade)) between 1 and 15),
  taxa_entrega numeric(10,2) check (taxa_entrega between 0 and 999),
  aviso_fone text check (aviso_fone ~ '^55[0-9]{10,11}$'),
  aviso_chave text check (aviso_chave ~ '^[A-Za-z0-9]{3,64}$'),
  aviso_topico text check (aviso_topico ~ '^[A-Za-z0-9_-]{20,64}$'),
  check (pix_chave is null or (pix_nome is not null and pix_cidade is not null)),
  check ((aviso_fone is null) = (aviso_chave is null))
);
insert into public.ajustes default values on conflict do nothing;
alter table public.ajustes enable row level security;
revoke all on public.ajustes from anon, authenticated;
grant select on public.ajustes to authenticated;
grant update (pix_chave, pix_nome, pix_cidade, taxa_entrega, aviso_fone, aviso_chave, aviso_topico) on public.ajustes to authenticated;
drop policy if exists "admin ve ajustes" on public.ajustes;
drop policy if exists "admin edita ajustes" on public.ajustes;
create policy "admin ve ajustes" on public.ajustes for select to authenticated using ((select private.eh_admin()));
create policy "admin edita ajustes" on public.ajustes for update to authenticated using ((select private.eh_admin())) with check ((select private.eh_admin()));

alter table public.pedidos add column if not exists taxa numeric(10,2);
alter table public.pedidos add column if not exists confirmado_em timestamptz;
alter table public.pedidos add column if not exists pago_em timestamptz;
-- O cliente disse que pagou (falta conferir no banco) e o código que vai no Pix dele.
alter table public.pedidos add column if not exists pix_informado boolean not null default false;
alter table public.pedidos add column if not exists pix_ref text;
grant update (total, a_consultar, confirmado_em, pago_em) on public.pedidos to authenticated;

-- O que o site precisa para mostrar o Pix ao clicar em Comprar. A chave fica visível para quem compra.
create or replace function public.loja() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('taxa_entrega', taxa_entrega, 'pix', case when pix_chave is not null then
    jsonb_build_object('chave', pix_chave, 'nome', pix_nome, 'cidade', pix_cidade) end) from public.ajustes;
$$;
revoke all on function public.loja() from public;
grant execute on function public.loja() to anon, authenticated;

-- Envia um aviso curto. Nunca inclui dados do cliente, porque passa por serviços de terceiros.
-- O envio é feito em segundo plano; se falhar, não atrapalha o pedido.
create or replace function private.avisar(a public.ajustes, texto text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if a.aviso_fone is not null then
    begin
      perform net.http_get(url := 'https://api.callmebot.com/whatsapp.php',
        params := jsonb_build_object('phone', '+' || a.aviso_fone, 'text', texto, 'apikey', a.aviso_chave), timeout_milliseconds := 15000);
    exception when others then raise warning 'aviso whatsapp: %', sqlerrm; end;
  end if;
  if a.aviso_topico is not null then
    begin
      perform net.http_post(url := 'https://ntfy.sh/', headers := '{"Content-Type":"application/json"}'::jsonb, timeout_milliseconds := 15000,
        body := jsonb_build_object('topic', a.aviso_topico, 'title', 'Zauza', 'message', texto, 'priority', 4, 'click', 'https://zauzaveg.vercel.app/admin/'));
    exception when others then raise warning 'aviso celular: %', sqlerrm; end;
  end if;
end $$;
revoke all on function private.avisar(public.ajustes, text) from public;

create or replace function private.reais(v numeric) returns text
language sql immutable set search_path = '' as $$ select 'R$ ' || replace(to_char(v, 'FM9999990.00'), '.', ',') $$;
revoke all on function private.reais(numeric) from public;

create or replace function private.pedido_novo() returns trigger
language plpgsql security definer set search_path = '' as $$
declare a public.ajustes;
begin
  select * into a from public.ajustes;
  perform private.avisar(a, 'Compra confirmada nº ' || new.id || ' (' || case when new.entrega then 'entrega' else 'retirada' end || '). '
    || case when new.a_consultar then case when new.total > 0 then private.reais(new.total) || ' + itens a consultar' else 'Valor a consultar' end else private.reais(new.total) end
    || '. ' || case when new.pix_informado then 'O cliente diz que pagou o Pix: confira no banco. ' else '' end || 'Painel: https://zauzaveg.vercel.app/admin/');
  return new;
end $$;
revoke all on function private.pedido_novo() from public;
drop trigger if exists avisar_pedido on public.pedidos;
create trigger avisar_pedido after insert on public.pedidos for each row execute function private.pedido_novo();

-- Segurança: se alguém trocar a chave Pix ou o destino dos avisos, quem recebia antes fica sabendo.
create or replace function private.ajustes_mudou() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.pix_chave is distinct from new.pix_chave then
    perform private.avisar(old, 'Atenção: a chave Pix do site da Zauza foi alterada no painel. Se não foi você, troque a senha e confira os ajustes agora.');
  end if;
  if (old.aviso_fone, old.aviso_topico) is distinct from (new.aviso_fone, new.aviso_topico) then
    perform private.avisar(old, 'Atenção: o destino dos avisos do site da Zauza foi alterado no painel. Se não foi você, troque a senha agora.');
  end if;
  return new;
end $$;
revoke all on function private.ajustes_mudou() from public;
drop trigger if exists vigiar_ajustes on public.ajustes;
create trigger vigiar_ajustes after update on public.ajustes for each row execute function private.ajustes_mudou();

create or replace function public.testar_aviso() returns boolean
language plpgsql security definer set search_path = '' as $$
declare a public.ajustes;
begin
  if not private.eh_admin() then raise exception 'sem_permissao'; end if;
  select * into a from public.ajustes;
  if a.aviso_fone is null and a.aviso_topico is null then return false; end if;
  perform private.avisar(a, 'Teste da Zauza: os avisos de pedido novo estão funcionando.');
  return true;
end $$;
revoke all on function public.testar_aviso() from public, anon;
grant execute on function public.testar_aviso() to authenticated;

create or replace function public.fazer_pedido(dados jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_nome text; v_fone text; v_ent boolean; v_end jsonb; v_itens jsonb; v_total numeric; v_cons boolean;
  v_pedidos int; v_achados int; v_aceita boolean; v_cli uuid; v_num bigint;
  v_aj public.ajustes; v_taxa numeric; v_combinar boolean := false;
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

  -- A taxa definida nos ajustes entra em toda entrega. Sem taxa, ou fora de Chapecó, a diferença fica a combinar.
  select * into v_aj from public.ajustes;
  if v_ent then
    v_taxa := v_aj.taxa_entrega;
    v_combinar := v_taxa is null or translate(lower(v_end->>'cidade'), 'óò', 'oo') <> 'chapeco';
  end if;
  v_total := v_total + coalesce(v_taxa, 0);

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

  insert into public.pedidos (cliente_id, nome, telefone, entrega, endereco, itens, total, a_consultar, observacao, taxa, pix_informado, pix_ref)
  values (v_cli, v_nome, v_fone, v_ent, v_end, v_itens, v_total, v_cons, private.limpa(dados->>'observacao', 500), v_taxa,
    coalesce((dados->>'pix_pago')::boolean, false) and v_aj.pix_chave is not null, left(regexp_replace(coalesce(dados->>'pix_ref', ''), '[^A-Za-z0-9]', '', 'g'), 25))
  returning id into v_num;
  return jsonb_build_object('numero', v_num, 'itens', v_itens, 'taxa', v_taxa, 'frete_a_combinar', v_combinar, 'total', v_total, 'a_consultar', v_cons);
end $$;
revoke all on function public.fazer_pedido(jsonb) from public;
grant execute on function public.fazer_pedido(jsonb) to anon, authenticated;
