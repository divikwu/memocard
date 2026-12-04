import { renderElement, type RenderProp } from "@ui-sdk/react/primitive";

// The SDK owns its part attributes. Apply the product slot at the final render so
// composed controls retain the selectors used by themes, gestures and consumers.
export function renderSlot<State>(tag: string, slot: string, props: { render?: RenderProp<State>; "data-slot"?: string; role?: React.AriaRole }) {
  return (attributes: Record<string, unknown>, state: State) => renderElement(tag, {
    ...attributes,
    // WebKit needs an explicit tab stop on native buttons. Preserve roving tab indices.
    ...(tag === "button" && { tabIndex: attributes.tabIndex ?? 0 }),
    ...(props.role && { role: props.role }),
    "data-slot": props["data-slot"] ?? slot,
  }, props.render, state);
}
