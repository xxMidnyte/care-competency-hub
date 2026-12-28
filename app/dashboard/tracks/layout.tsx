import type { ReactNode } from "react";
import { PremiumFeatureGuard } from "@/components/PremiumFeatureGuard";

export default function TracksLayout({ children }: { children: ReactNode }) {
  return (
    <PremiumFeatureGuard feature="tracks" title="Career tracks">
      {children}
    </PremiumFeatureGuard>
  );
}
