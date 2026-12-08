// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/themes/ui-luma.sources.json.
"use client"

import { renderSlot } from "./part-render"
import { themeScopeStyle, useThemeScopeProps } from "./theme-scope"
import * as React from "react"
import { Select as SelectPrimitive, SelectContent as SelectContentPrimitive, SelectGroup as SelectGroupPrimitive, SelectGroupLabel, SelectItem as SelectItemPrimitive, SelectItemIndicator, SelectItemText, SelectList, SelectScrollDownArrow, SelectScrollUpArrow, SelectSeparator as SelectSeparatorPrimitive, SelectTrigger as SelectTriggerPrimitive, SelectValue as SelectValuePrimitive } from "@ui-sdk/react/select"
import { cnState } from "../lib/utils"

import { HugeiconsIcon } from "@hugeicons/react"
import ArrowDown01Icon from "@hugeicons/core-free-icons/ArrowDown01Icon"
import ArrowUp01Icon from "@hugeicons/core-free-icons/ArrowUp01Icon"
import Tick02Icon from "@hugeicons/core-free-icons/Tick02Icon"
import ChevronDownIcon from "@hugeicons/core-free-icons/ChevronDownIcon"

const Select = SelectPrimitive

function SelectGroup({ className, ...props }: React.ComponentProps<typeof SelectGroupPrimitive>) {
  return (
    <SelectGroupPrimitive
      data-slot="select-group"
      className={cnState(className, "scroll-my-1 p-1")}
      {...props}
    />
  )
}

function SelectValue({ className, ...props }: React.ComponentProps<typeof SelectValuePrimitive>) {
  return (
    <SelectValuePrimitive
      data-slot="select-value"
      className={cnState(className, "flex flex-1 text-left")}
      {...props}
    />
  )
}

function SelectTrigger({
  className,
  size = "default",
  children,
  ...props
}: Omit<React.ComponentProps<typeof SelectTriggerPrimitive>, "children"> & { children?: React.ReactNode } & {
  size?: "sm" | "default"
}) {
  return (
    <SelectTriggerPrimitive
      data-slot="select-trigger"
      tabIndex={0}
      data-size={size}
      className={cnState(
        className,
        "flex w-fit items-center justify-between gap-1.5 rounded-control border border-transparent bg-control px-3 py-2 text-sm whitespace-nowrap transition-[color,box-shadow,background-color] outline-none disabled:cursor-not-allowed disabled:opacity-50 aria-invalid:border-control-error-border aria-invalid:ring-3 aria-invalid:ring-control-error-ring data-placeholder:text-control-secondary data-[size=default]:h-element-md data-[size=sm]:h-element-sm *:data-[slot=select-value]:line-clamp-1 *:data-[slot=select-value]:flex *:data-[slot=select-value]:items-center *:data-[slot=select-value]:gap-1.5 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg:not([class*='size-'])]:size-4 focus-visible:focus-ring"
      )}
      {...props}
    >
      {children}
      <HugeiconsIcon icon={ChevronDownIcon} strokeWidth={2} aria-hidden="true" className="pointer-events-none size-4 text-control-secondary" />
    </SelectTriggerPrimitive>
  )
}

function SelectContent({
  className,
  children,
  side = "bottom",
  sideOffset = 4,
  align = "center",
  alignOffset = 0,
  alignItemWithTrigger = true,
  ...props
}: React.ComponentProps<typeof SelectContentPrimitive>) {
  const scope = useThemeScopeProps()
  return (
    <SelectContentPrimitive
      {...scope}
      side={side}
      sideOffset={sideOffset}
      align={align}
      alignOffset={alignOffset}
      alignItemWithTrigger={alignItemWithTrigger}
      data-slot="select-content"
      data-align-trigger={alignItemWithTrigger}
      className={cnState(className, scope.className, "isolate z-50",
        "relative isolate z-50 max-h-(--available-height) w-[calc(var(--anchor-width)+var(--spacing-1)*2)] min-w-36 origin-(--transform-origin) overflow-x-hidden overflow-y-auto rounded-popover bg-popover text-primary surface-floating shadow-high border duration-fast-min ease-standard data-[align-trigger=true]:animate-none data-[side=bottom]:slide-in-from-top-2 data-[side=inline-end]:slide-in-from-left-2 data-[side=inline-start]:slide-in-from-right-2 data-[side=left]:slide-in-from-right-2 data-[side=top]:slide-in-from-bottom-2 data-open:animate-in data-open:fade-in-0 data-open:zoom-in-95 data-closed:animate-out data-closed:fill-mode-forwards data-closed:fade-out-0 data-closed:zoom-out-95"
      )}
      {...props}
      style={themeScopeStyle(scope.style, props.style)}
      >
      <SelectScrollUpButton />
      <SelectList className="p-1 has-[>[data-slot=select-group]]:p-0">{children}</SelectList>
      <SelectScrollDownButton />
      </SelectContentPrimitive>
  )
}

function SelectLabel({
  className,
  ...props
}: React.ComponentProps<typeof SelectGroupLabel>) {
  return (
    <SelectGroupLabel
      data-slot="select-label"
      className={cnState(className, "px-3 py-2.5 text-xs text-secondary")}
      {...props}
      render={renderSlot("div", "select-label", props)}
    />
  )
}

function SelectItem({
  className,
  children,
  leadingIcon,
  ...props
}: Omit<React.ComponentProps<typeof SelectItemPrimitive>, "children"> & { children?: React.ReactNode; leadingIcon?: React.ReactNode }) {
  return (
    <SelectItemPrimitive
      data-slot="select-item"
      className={cnState(
        className,
        "relative flex w-full cursor-default items-center gap-2.5 rounded-element min-h-element-sm px-2 py-1 text-sm font-normal outline-hidden select-none focus-visible:focus-ring focus:bg-accent-muted focus:text-menu-focus data-disabled:pointer-events-none data-disabled:opacity-50 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg]:text-secondary [&_svg:not([class*='size-'])]:size-4 *:[span]:last:flex *:[span]:last:items-center *:[span]:last:gap-2"
      )}
      {...props}
    >
      {leadingIcon}
      <SelectItemText className="flex flex-1 shrink-0 gap-2 whitespace-nowrap">
        {children}
      </SelectItemText>
      <SelectItemIndicator
        render={
          <span className="pointer-events-none flex size-4 shrink-0 items-center justify-center" />
        }
      >
        <HugeiconsIcon icon={Tick02Icon} strokeWidth={2} aria-hidden="true" className="pointer-events-none" />
      </SelectItemIndicator>
    </SelectItemPrimitive>
  )
}

function SelectSeparator({
  className,
  ...props
}: React.ComponentProps<typeof SelectSeparatorPrimitive>) {
  return (
    <SelectSeparatorPrimitive
      data-slot="select-separator"
      className={cnState(className, "pointer-events-none -mx-1 my-1.5 h-px bg-divider")}
      {...props}
    />
  )
}

function SelectScrollUpButton({
  className,
  ...props
}: React.ComponentProps<typeof SelectScrollUpArrow>) {
  return (
    <SelectScrollUpArrow
      data-slot="select-scroll-up-button"
      className={cnState(
        className,
        "top-0 z-10 flex w-full cursor-default items-center justify-center bg-popover py-1 [&_svg:not([class*='size-'])]:size-4"
      )}
      {...props}
    >
      <HugeiconsIcon icon={ArrowUp01Icon} strokeWidth={2} aria-hidden="true" />
    </SelectScrollUpArrow>
  )
}

function SelectScrollDownButton({
  className,
  ...props
}: React.ComponentProps<typeof SelectScrollDownArrow>) {
  return (
    <SelectScrollDownArrow
      data-slot="select-scroll-down-button"
      className={cnState(
        className,
        "bottom-0 z-10 flex w-full cursor-default items-center justify-center bg-popover py-1 [&_svg:not([class*='size-'])]:size-4"
      )}
      {...props}
    >
      <HugeiconsIcon icon={ArrowDown01Icon} strokeWidth={2} aria-hidden="true" />
    </SelectScrollDownArrow>
  )
}

export {
  Select,
  SelectContent,
  SelectGroup,
  SelectItem,
  SelectLabel,
  SelectScrollDownButton,
  SelectScrollUpButton,
  SelectSeparator,
  SelectTrigger,
  SelectValue,
}
