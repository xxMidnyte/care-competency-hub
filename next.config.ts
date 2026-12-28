import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Old URLs that were merged into /dashboard. Query strings are kept.
  async redirects() {
    return [
      { source: "/manager", destination: "/dashboard/manager", permanent: false },
      { source: "/manager/assign", destination: "/dashboard/manager/assign", permanent: false },
      { source: "/my-competencies", destination: "/dashboard/my-competencies", permanent: false },
      { source: "/dashboard/competencies", destination: "/dashboard/library", permanent: false },
      {
        source: "/dashboard/competencies/ai-builder",
        destination: "/dashboard/ai-builder",
        permanent: false,
      },
    ];
  },
};

export default nextConfig;
