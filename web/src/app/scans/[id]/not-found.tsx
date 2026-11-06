import Link from "next/link";

export default function NotFound() {
  return (
    <main className="mx-auto max-w-lg px-6 py-24">
      <p className="font-serif text-4xl">That scan isn't on file.</p>
      <Link href="/" className="mt-6 inline-block text-sm underline">
        Back to scans
      </Link>
    </main>
  );
}
