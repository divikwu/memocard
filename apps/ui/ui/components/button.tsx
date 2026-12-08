// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/themes/ui-luma.sources.json.
import { renderSlot } from "./part-render"
import { Button as ButtonPrimitive } from "@ui-sdk/react/button"
import { cva, type VariantProps } from "class-variance-authority"
import { cnState } from "../lib/utils"

const buttonVariants = cva(
  "group/button inline-flex shrink-0 items-center justify-center rounded-control border border-transparent bg-clip-padding text-sm font-medium whitespace-nowrap transition-all outline-none select-none active:not-aria-[haspopup]:translate-y-px disabled:pointer-events-none disabled:opacity-50 aria-invalid:border-control-error-border aria-invalid:ring-3 aria-invalid:ring-control-error-ring [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg:not([class*='size-'])]:size-4 focus-visible:focus-ring",
  {
    variants: {
      variant: {
        default: "bg-accent-bg text-on-accent hover:bg-accent-bg/[var(--web-primary-hover-opacity,80%)]",
        outline:
          "border-border bg-outline-surface hover:bg-outline-hover hover:text-primary aria-expanded:bg-muted aria-expanded:text-primary",
        raised: "border-border bg-action text-primary button-feedback",
        secondary: "bg-control text-primary button-feedback",
        ghost:
          "hover:bg-overlay-hover hover:text-primary aria-expanded:bg-muted aria-expanded:text-primary aria-expanded:hover:bg-overlay-hover",
        destructive:
          "bg-danger-surface text-error hover:bg-danger-hover focus-visible:focus-ring",
        link: "text-accent underline-offset-4 hover:underline",
      },
      size: {
        default:
          "h-element-md gap-1.5 px-3 has-data-[icon=inline-end]:pr-2.5 has-data-[icon=inline-start]:pl-2.5",
        xs: "h-6 gap-1 px-2.5 text-xs has-data-[icon=inline-end]:pr-2 has-data-[icon=inline-start]:pl-2 [&_svg:not([class*='size-'])]:size-3",
        sm: "h-element-sm gap-1 px-3 has-data-[icon=inline-end]:pr-2 has-data-[icon=inline-start]:pl-2",
        lg: "h-element-lg gap-1.5 px-4 has-data-[icon=inline-end]:pr-3 has-data-[icon=inline-start]:pl-3",
        icon: "size-element-md",
        "icon-xs": "size-6 [&_svg:not([class*='size-'])]:size-3",
        "icon-sm": "size-element-sm",
        "icon-lg": "size-element-lg",
      },
    },
    defaultVariants: {
      variant: "default",
      size: "default",
    },
  }
)

function Button({
  className,
  variant = "default",
  size = "default",
  ...props
}: Omit<React.ComponentProps<typeof ButtonPrimitive>, "children"> & { children?: React.ReactNode } & VariantProps<typeof buttonVariants>) {
  return (
    <ButtonPrimitive
      data-slot="button"
      className={cnState(className, buttonVariants({ variant, size }))}
      {...props}
      render={renderSlot("button", "button", props)}
    />
  )
}

export { Button, buttonVariants }
