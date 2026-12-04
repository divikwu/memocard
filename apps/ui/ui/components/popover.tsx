// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/themes/ui-luma.sources.json.
"use client"

import { themeScopeStyle, useThemeScopeProps } from "./theme-scope"
import { renderSlot } from "./part-render"
import * as React from "react"
import { Popover as PopoverPrimitive, PopoverContent as PopoverContentPrimitive, PopoverDescription as PopoverDescriptionPrimitive, PopoverTitle as PopoverTitlePrimitive, PopoverTrigger as PopoverTriggerPrimitive } from "@ui-sdk/react/popover"
import { cn, cnState } from "../lib/utils"

function Popover({ ...props }: React.ComponentProps<typeof PopoverPrimitive>) {
  return <PopoverPrimitive container={globalThis.document?.body} data-slot="popover" {...props} />
}

function PopoverTrigger({ ...props }: React.ComponentProps<typeof PopoverTriggerPrimitive>) {
  return <PopoverTriggerPrimitive {...props} render={renderSlot("button", "popover-trigger", props)} />
}

function PopoverContent({
  className,
  align = "center",
  alignOffset = 0,
  side = "bottom",
  sideOffset = 4,
  anchor,
  collisionPadding,
  ...props
}: React.ComponentProps<typeof PopoverContentPrimitive>) {
  const scope = useThemeScopeProps()
  return (
    <PopoverContentPrimitive
      {...scope}
      align={align}
      alignOffset={alignOffset}
      side={side}
      sideOffset={sideOffset}
      anchor={anchor}
      collisionPadding={collisionPadding}
      data-slot="popover-content"
      className={cnState(className, scope.className, "isolate z-50",
        "z-50 flex w-72 origin-(--transform-origin) flex-col gap-4 rounded-popover bg-popover p-4 text-sm font-normal text-primary [&_button]:font-normal [&_svg]:text-secondary surface-floating shadow-high border outline-hidden duration-fast-min ease-standard data-[side=bottom]:slide-in-from-top-2 data-[side=inline-end]:slide-in-from-left-2 data-[side=inline-start]:slide-in-from-right-2 data-[side=left]:slide-in-from-right-2 data-[side=right]:slide-in-from-left-2 data-[side=top]:slide-in-from-bottom-2 data-open:animate-in data-open:fade-in-0 data-open:zoom-in-95 data-closed:animate-out data-closed:fill-mode-forwards data-closed:fade-out-0 data-closed:zoom-out-95"
      )}
      {...props}
      render={renderSlot("div", "popover-content", props)}
      style={themeScopeStyle(scope.style, props.style)}
    />
  )
}

function PopoverHeader({ className, ...props }: React.ComponentProps<"div">) {
  return (
    <div
      data-slot="popover-header"
      className={cn("flex flex-col gap-1 text-sm", className)}
      {...props}
    />
  )
}

function PopoverTitle({ className, ...props }: React.ComponentProps<typeof PopoverTitlePrimitive>) {
  return (
    <PopoverTitlePrimitive
      data-slot="popover-title"
      className={cnState(className, "text-base font-normal")}
      {...props}
    />
  )
}

function PopoverDescription({
  className,
  ...props
}: React.ComponentProps<typeof PopoverDescriptionPrimitive>) {
  return (
    <PopoverDescriptionPrimitive
      data-slot="popover-description"
      className={cnState(className, "text-secondary")}
      {...props}
    />
  )
}

function ScopedPopoverContent({ className, style, ...props }: React.ComponentProps<typeof PopoverContentPrimitive>) {
  const scope = useThemeScopeProps()
  return <PopoverContentPrimitive container={globalThis.document?.body} {...scope} {...props} render={renderSlot("div", "popover-content", props)} className={cnState(className, scope.className, "z-50")} style={themeScopeStyle(scope.style, style)} />
}

export {
  Popover,
  PopoverContent,
  ScopedPopoverContent,
  PopoverDescription,
  PopoverHeader,
  PopoverTitle,
  PopoverTrigger,
}
