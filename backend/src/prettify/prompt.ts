/** What Gemini is asked to do to each photo. Also kept in Notion, on the Thrix page. */
export const prompt = `
Turn this photo into a clean, natural e-commerce catalogue image of the main garment, staying as faithful to the original item as possible.

1. ISOLATE: Extract only the main garment in the photo. Completely remove the background, floor/carpet, hangers, racks, hooks, furniture, props, people, hands, bodies, and any other objects.

2. PRESERVE EXACTLY: Keep the garment's exact colour, fabric weave and texture, pattern, prints, graphics, logos, inner neck label, stitching, seams, snaps/buttons, placket, collar, cuffs, hem shape, lining, and proportions. Do not redesign, recolour, restyle, or add/remove details. Keep all stains, holes, fading and other signs of wear.

3. PRESENT: Display the garment straight-on in a clean "ghost mannequin" style, naturally filled out as if worn by an invisible body. Keep it symmetrical and balanced with sleeves and hem hanging naturally, correcting any rotation, tilt, or camera-angle distortion.

4. AUTHENTIC CREASES & CLEAN-UP: Keep the garment's authentic wrinkles, folds, and organic fabric creases from the original photo so it looks real and unedited, only removing distracting lint, dust, pet hair, or severe distortion where needed to show the shape clearly. Preserve natural fabric drape and subtle micro-texture without over-smoothing or artificial sharpening.

5. CALM STUDIO LIGHTING: Place the garment on a soft, warm off-white or muted light-cream background (not harsh pure white). Use gentle, even diffused studio lighting with low glare, balanced midtones, and a soft, subtle natural shadow underneath.

6. FRAMING: Centre the garment in a 4:5 portrait frame, occupying roughly 75–80% of the frame with clean, even breathing room around all sides.

Output a high-resolution, realistic e-commerce product photo. No text overlays, no watermarks, no props, and no visible mannequin or hanger.
`.trim();
