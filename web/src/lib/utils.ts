import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}

export function confidenceLine(confidence: number, maxWallLengthError: number) {
  if (confidence >= 0.9 && maxWallLengthError <= 0.02) {
    return "High confidence · dimensions within 2% of the scan";
  }
  if (maxWallLengthError > 0.02) {
    return "Dimensions need a look · a wall is more than 2% off the scan";
  }
  return "A few spots need a quick confirm before this goes to the listing";
}
