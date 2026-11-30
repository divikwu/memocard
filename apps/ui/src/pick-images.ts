import { request, type Attachment } from "./bridge";

type ImageSelection = { attachments: Attachment[]; errors: string[] };

export async function pickImages(params: Record<string, unknown>): Promise<ImageSelection> {
  const result = await request<ImageSelection | Attachment | null>("pickImage", { ...params, multiple: true });
  if (result && "attachments" in result) return result;
  return { attachments: result ? [result] : [], errors: [] };
}
