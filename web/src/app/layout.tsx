import type { Metadata } from "next";
import { Geist, Noto_Serif } from "next/font/google";
import "./globals.css";

const geistSans = Geist({
  variable: "--font-geist-sans",
  subsets: ["latin"],
});

const serif = Noto_Serif({
  variable: "--font-noto",
  subsets: ["latin"],
  weight: ["500", "600"],
});

export const metadata: Metadata = {
  title: "Beleef Floorplans",
  description: "LiDAR scans become listing floor plans and site plans. Review is a few taps, not a redraw.",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body className={`${geistSans.variable} ${serif.variable} font-sans antialiased`}>{children}</body>
    </html>
  );
}
