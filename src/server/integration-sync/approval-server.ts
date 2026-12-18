import "server-only";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { createSupabasePrivilegedServerClient } from "@/lib/supabase/privileged-server";

import { createIntegrationSyncApprovalService } from "./approval-service.mjs";
import { readAuthoritativeIntegrationSyncSource } from "./source-adapter";

export async function approveIntegrationSync({
  taskId,
  payloadVersion,
  destinationSnapshotVersion,
}: {
  taskId: string;
  payloadVersion: string;
  destinationSnapshotVersion: string;
}) {
  const sessionClient = await createSupabaseServerClient();
  const { data, error } = await sessionClient.auth.getUser();

  if (error || !data.user) {
    throw new Error("Authentication is required to approve integration sync");
  }

  const privilegedClient = createSupabasePrivilegedServerClient();
  const service = createIntegrationSyncApprovalService({
    getAuthenticatedActor: async () => ({ id: data.user.id }),
    readAuthoritativeSource: ({ taskId: sourceTaskId, actorId }: { taskId: string; actorId: string }) =>
      readAuthoritativeIntegrationSyncSource({
        client: privilegedClient,
        taskId: sourceTaskId,
        adminProfileId: actorId,
      }),
    payloadVersion,
    destinationSnapshotVersion,
    invokeRpc: async (name: string, params: Record<string, unknown>) => {
      const { data: result, error: rpcError } = await privilegedClient.rpc(name, params);
      if (rpcError) throw rpcError;
      return result;
    },
  });

  return service.approve({ taskId });
}

