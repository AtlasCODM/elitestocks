import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "@/hooks/useAuth";
import { tenantQueryKey } from "@/integrations/supabase/workspace";
import { getFinancialConfiguration } from "@/lib/financial-config.functions";

export function useFinancialConfiguration() {
  const { user } = useAuth();
  const fetchConfiguration = useServerFn(getFinancialConfiguration);
  return useQuery({
    queryKey: tenantQueryKey("financial-config", user?.id),
    queryFn: () => fetchConfiguration(),
    staleTime: 0,
    refetchInterval: 15_000,
    refetchOnMount: "always",
    refetchOnWindowFocus: true,
    retry: false,
  });
}
