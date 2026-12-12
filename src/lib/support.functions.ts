import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { supabaseAdmin } from "@/integrations/supabase/client.server";
import type { Tables } from "@/integrations/supabase/types";
import { requireAdmin } from "./admin.functions";

type SupportConversation = Tables<"support_conversations">;
type SupportMessage = Tables<"support_messages">;

async function withSignedAttachments(messages: SupportMessage[]) {
  return Promise.all(
    messages.map(async (message) => {
      if (!message.attachment_url) return { ...message, attachment_url: null };
      const { data } = await supabaseAdmin.storage
        .from("support-attachments")
        .createSignedUrl(message.attachment_url, 3600);
      return { ...message, attachment_url: data?.signedUrl ?? null };
    }),
  );
}

async function conversationPayload(conversation: SupportConversation | null, workspaceId: string) {
  if (!conversation) return { conversation: null, messages: [] };
  const { data: messages, error } = await supabaseAdmin
    .from("support_messages")
    .select("*")
    .eq("conversation_id", conversation.id)
    .eq("workspace_id", workspaceId)
    .order("created_at", { ascending: true })
    .order("id", { ascending: true });
  if (error) throw new Error(error.message);
  return { conversation, messages: await withSignedAttachments(messages ?? []) };
}

export const getSupportState = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data: conversation, error } = await supabaseAdmin
      .from("support_conversations")
      .select("*")
      .eq("workspace_id", context.workspaceId)
      .eq("user_id", context.userId)
      .order("updated_at", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) throw new Error(error.message);
    return conversationPayload(conversation, context.workspaceId);
  });

export const startSupportConversation = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("support_get_or_create_conversation", {
      p_workspace_id: context.workspaceId,
    });
    if (error) throw new Error(error.message);
    return conversationPayload(data as unknown as SupportConversation, context.workspaceId);
  });

const MessageInput = z.object({
  conversationId: z.string().uuid(),
  content: z.string().trim().max(4000).default(""),
  attachmentPath: z.string().trim().max(500).nullable().optional(),
  attachmentType: z.enum(["image/jpeg", "image/png", "image/webp"]).nullable().optional(),
});
export const sendSupportMessage = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => MessageInput.parse(data))
  .handler(async ({ context, data }) => {
    const attachmentPath = data.attachmentPath ?? null;
    const extensionByType = {
      "image/jpeg": "jpeg",
      "image/png": "png",
      "image/webp": "webp",
    } as const;
    if (Boolean(attachmentPath) !== Boolean(data.attachmentType))
      throw new Error("Attachment path and image type must be provided together");
    if (attachmentPath) {
      const expectedFile = new RegExp(
        `^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.${extensionByType[data.attachmentType!]}$`,
        "i",
      );
      const [ownerId, fileName, ...extraSegments] = attachmentPath.split("/");
      if (
        ownerId !== context.userId ||
        extraSegments.length !== 0 ||
        !expectedFile.test(fileName ?? "")
      )
        throw new Error("Support attachments must belong to your own account");
    }
    const { data: message, error } = await context.supabase.rpc("support_send_message", {
      p_workspace_id: context.workspaceId,
      p_conversation_id: data.conversationId,
      p_content: data.content,
      p_attachment_url: attachmentPath,
      p_attachment_type: data.attachmentType ?? null,
    });
    if (error) throw new Error(error.message);
    const [withUrl] = await withSignedAttachments([message as unknown as SupportMessage]);
    return withUrl;
  });

const ConversationInput = z.object({ conversationId: z.string().uuid() });
export const markSupportRead = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => ConversationInput.parse(data))
  .handler(async ({ context, data }) => {
    const { error } = await context.supabase.rpc("support_mark_read", {
      p_workspace_id: context.workspaceId,
      p_conversation_id: data.conversationId,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const getSupportConversation = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => ConversationInput.parse(data))
  .handler(async ({ context, data }) => {
    const { data: conversation, error } = await supabaseAdmin
      .from("support_conversations")
      .select("*")
      .eq("workspace_id", context.workspaceId)
      .eq("id", data.conversationId)
      .maybeSingle();
    if (error) throw new Error(error.message);
    if (!conversation) throw new Error("Conversation not found");
    if (conversation.user_id !== context.userId)
      await requireAdmin(context.supabase, context.userId, context.workspaceId);
    return conversationPayload(conversation, context.workspaceId);
  });

export const getSupportInbox = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: conversations, error } = await supabaseAdmin
      .from("support_conversations")
      .select("*")
      .eq("workspace_id", context.workspaceId)
      .order("status", { ascending: true })
      .order("updated_at", { ascending: false });
    if (error) throw new Error(error.message);
    const userIds = [...new Set((conversations ?? []).map((item) => item.user_id))];
    const { data: profiles, error: profileError } = userIds.length
      ? await supabaseAdmin.from("profiles").select("id,email,display_name").in("id", userIds)
      : { data: [], error: null };
    if (profileError) throw new Error(profileError.message);
    const { data: messages, error: messageError } = conversations?.length
      ? await supabaseAdmin
          .from("support_messages")
          .select("*")
          .eq("workspace_id", context.workspaceId)
          .in(
            "conversation_id",
            conversations.map((item) => item.id),
          )
          .order("created_at", { ascending: false })
      : { data: [], error: null };
    if (messageError) throw new Error(messageError.message);
    const latest = new Map<string, SupportMessage>();
    for (const message of messages ?? [])
      if (!latest.has(message.conversation_id)) latest.set(message.conversation_id, message);
    const unread = new Map<string, number>();
    for (const message of messages ?? [])
      if (!message.read_at && message.sender_role === "user")
        unread.set(message.conversation_id, (unread.get(message.conversation_id) ?? 0) + 1);
    return {
      conversations: (conversations ?? []).map((conversation) => ({
        ...conversation,
        profile: (profiles ?? []).find((profile) => profile.id === conversation.user_id) ?? null,
        latestMessage: latest.get(conversation.id) ?? null,
        unreadCount: unread.get(conversation.id) ?? 0,
      })),
    };
  });

export const resolveSupportConversation = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => ConversationInput.parse(data))
  .handler(async ({ context, data }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: conversation, error } = await context.supabase.rpc(
      "support_resolve_conversation",
      { p_workspace_id: context.workspaceId, p_conversation_id: data.conversationId },
    );
    if (error) throw new Error(error.message);
    return conversation as unknown as SupportConversation;
  });
