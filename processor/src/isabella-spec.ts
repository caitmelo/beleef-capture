/** Measured from references/caitlin/stone-3d-isabella-street.jpg at 6000×4000. */

export const ISABELLA = {
  sheet: { width: 6000, height: 4000 },
  plan: {
    /** Non-white building, including the garage, excluding the disclaimer. */
    left: 948,
    right: 5275,
    top: 616,
    bottom: 3390,
  },
  walls: {
    /** Dark cap sampled across a horizontal wall (y 1145–1162). */
    topRgb: [37, 37, 37] as const,
    /** Grey side immediately beside that cap. */
    sideRgb: [120, 120, 122] as const,
    /**
     * Uniform dark-band thickness. Vertical runs median 39 px on the 6000-wide sheet.
     * Horizontal runs are compared in the same pixels, not as a fraction of sheet height,
     * because the walls themselves are one thickness.
     */
    verticalThicknessPx: 39,
    horizontalThicknessPx: 39,
  },
  arrow: {
    left: 5193,
    right: 5428,
    top: 3075,
    bottom: 3451,
  },
  text: {
    /** Isabella has no room names on the plan. This is the disclaimer cap, the small readable text. */
    disclaimerCapPx: 57,
    disclaimerRgb: [0, 0, 0] as const,
    addressCapPx: 106,
  },
} as const;

export function isabellaFractions() {
  const { sheet, plan, arrow, walls, text } = ISABELLA;
  return {
    planWidth: (plan.right - plan.left) / sheet.width,
    marginLeft: plan.left / sheet.width,
    marginRight: (sheet.width - plan.right) / sheet.width,
    marginTop: plan.top / sheet.height,
    marginBottom: (sheet.height - plan.bottom) / sheet.height,
    wallVertical: walls.verticalThicknessPx / sheet.width,
    wallHorizontal: walls.horizontalThicknessPx / sheet.width,
    arrowWidth: (arrow.right - arrow.left) / sheet.width,
    arrowHeight: (arrow.bottom - arrow.top) / sheet.height,
    arrowMarginRight: (sheet.width - arrow.right) / sheet.width,
    arrowMarginBottom: (sheet.height - arrow.bottom) / sheet.height,
    labelCap: text.disclaimerCapPx / sheet.height,
  };
}
