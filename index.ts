// Função "gerenciar-usuarios" — roda no servidor do Supabase (Edge Function).
// Só a administração do sistema (usuarios.admin = true) consegue usar.
// Ações: "criar" (novo usuário com senha provisória) e "redefinir" (nova senha provisória).
import { createClient } from "npm:@supabase/supabase-js@2.119.2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const PAPEIS = ["colaborador", "supervisor", "coordenador"];

function senhaProvisoria(): string {
  const letras = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(10));
  let s = "";
  for (const b of bytes) s += letras[b % letras.length];
  return s.slice(0, 5) + "-" + s.slice(5);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ erro: "Método não permitido." }, 405);
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const adm = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });

    // Quem está chamando?
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: quem, error: errQuem } = await adm.auth.getUser(token);
    if (errQuem || !quem?.user) return json({ erro: "Sessão expirada. Entre de novo." }, 401);
    const { data: eu } = await adm.from("usuarios").select("admin").eq("id", quem.user.id).maybeSingle();
    if (!eu?.admin) return json({ erro: "Só a administração do sistema pode cadastrar usuários." }, 403);

    const body = await req.json().catch(() => ({}));

    if (body.acao === "criar") {
      const email = String(body.email || "").trim().toLowerCase();
      const nome = String(body.nome || "").trim();
      const papel = String(body.papel || "");
      if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return json({ erro: "E-mail inválido." }, 400);
      if (!nome) return json({ erro: "Informe o nome." }, 400);
      if (!PAPEIS.includes(papel)) return json({ erro: "Papel inválido." }, 400);

      const senha = senhaProvisoria();
      const { data: novo, error } = await adm.auth.admin.createUser({
        email, password: senha, email_confirm: true, user_metadata: { nome },
      });
      if (error || !novo?.user) {
        const msg = /already|registered|exists/i.test(error?.message || "")
          ? "Já existe um usuário com este e-mail." : "Não foi possível criar o usuário: " + (error?.message || "");
        return json({ erro: msg }, 400);
      }
      const id = novo.user.id;
      // a conta nasce "pendente" pelo gatilho do banco; aqui já recebe nome e papel
      await adm.from("usuarios").upsert({ id, email, nome, papel, trocar_senha: true }, { onConflict: "id" });
      if (papel === "colaborador" && body.colaborador_id) {
        await adm.from("colaboradores").update({ usuario_id: id })
          .eq("id", body.colaborador_id).is("usuario_id", null);
      }
      return json({ id, email, senha });
    }

    if (body.acao === "redefinir") {
      const id = String(body.id || "");
      if (!id) return json({ erro: "Usuário não informado." }, 400);
      if (id === quem.user.id) return json({ erro: "Para a sua própria senha, use \"Trocar senha\"." }, 400);
      const senha = senhaProvisoria();
      const { error } = await adm.auth.admin.updateUserById(id, { password: senha });
      if (error) return json({ erro: "Não foi possível gerar a nova senha." }, 400);
      await adm.from("usuarios").update({ trocar_senha: true }).eq("id", id);
      return json({ senha });
    }

    return json({ erro: "Ação desconhecida." }, 400);
  } catch (e) {
    return json({ erro: "Erro inesperado no servidor." }, 500);
  }
});
