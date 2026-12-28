import type { ReactNode } from "react";
import { PremiumFeatureGuard } from "@/components/PremiumFeatureGuard";

export default function AiBuilderLayout({ children }: { children: ReactNode }) {
  return (
    <PremiumFeatureGuard feature="ai_builder" title="AI competency builder">
      {children}
    </PremiumFeatureGuard>
  );
}
