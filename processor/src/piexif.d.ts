declare module "piexifjs" {
  const piexif: {
    dump: (obj: unknown) => string;
    insert: (exif: string, jpeg: string) => string;
    load: (jpeg: string) => {
      "0th"?: Record<number, unknown>;
      Exif?: Record<number, unknown>;
      GPS?: Record<number, unknown>;
    };
    ImageIFD: Record<string, number>;
    ExifIFD: Record<string, number>;
    GPSIFD: Record<string, number>;
  };
  export default piexif;
}
