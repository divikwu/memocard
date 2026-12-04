// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/themes/ui-luma.sources.json.
"use client"

import { renderSlot } from "./part-render"
import { themeScopeStyle, useThemeScopeProps } from "./theme-scope"
import * as React from "react"
import { useIsMobile } from "@ui/hooks/use-mobile"
import { createMenuController, Menu, MenuCheckboxItem, MenuContent, MenuGroup, MenuGroupLabel, MenuItem, MenuItemIndicator, MenuRadioGroup, MenuRadioItem, MenuSeparator, MenuSub, MenuSubTrigger, MenuTrigger } from "@ui-sdk/react/menu"
import { cn, cnState } from "../lib/utils"

import { HugeiconsIcon } from "@hugeicons/react"
import ArrowRight01Icon from "@hugeicons/core-free-icons/ArrowRight01Icon"
import Tick02Icon from "@hugeicons/core-free-icons/Tick02Icon"

function useHoverMenu(enabled = true) {
  const [controller] = React.useState(() => createMenuController())
  const timer = React.useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  const hovering = React.useRef(false)
  const cancelTimer = () => clearTimeout(timer.current)
  React.useEffect(() => cancelTimer, [])

  const leave = () => {
    cancelTimer()
    if (hovering.current) timer.current = setTimeout(() => {
      hovering.current = false
      controller.close({ reason: "trigger-hover" })
    }, 180)
  }
  return {
    controller,
    trigger: {
      onPointerEnter(event: React.PointerEvent<HTMLElement>) {
        if (!enabled || event.pointerType !== "mouse") return
        cancelTimer()
        if (controller.isOpen()) return
        const anchor = event.currentTarget
        const nativeEvent = event.nativeEvent
        timer.current = setTimeout(() => {
          hovering.current = true
          void controller.open({ anchor, reason: "trigger-hover", event: nativeEvent, focus: "none" })
        }, 120)
      },
      onPointerLeave: leave,
      onPointerDown() { cancelTimer(); hovering.current = false },
      onKeyDown() { cancelTimer(); hovering.current = false },
    },
    enter: cancelTimer,
    leave,
  }
}

function DropdownMenu({ ...props }: React.ComponentProps<typeof Menu>) {
  return <Menu container={globalThis.document?.body} data-slot="dropdown-menu" {...props} />
}

function DropdownMenuTrigger({ ...props }: React.ComponentProps<typeof MenuTrigger>) {
  return <MenuTrigger data-slot="dropdown-menu-trigger" {...props} render={renderSlot("button", "dropdown-menu-trigger", props)} />
}

function DropdownMenuContent({
  align = "start",
  alignOffset = 0,
  side = "bottom",
  sideOffset = 4,
  collisionPadding = 12,
  className,
  ...props
}: React.ComponentProps<typeof MenuContent>) {
  const scope = useThemeScopeProps()
  return (
    <MenuContent
      {...scope}
      align={align}
      alignOffset={alignOffset}
      side={side}
      sideOffset={sideOffset}
      collisionPadding={collisionPadding}
      data-slot="dropdown-menu-content"
      className={cnState(className, scope.className, "isolate z-50",
        "z-50 max-h-(--available-height) w-(--anchor-width) min-w-48 origin-(--transform-origin) overflow-x-hidden overflow-y-auto rounded-popover bg-popover p-1 text-primary surface-floating shadow-high border duration-fast-min ease-standard outline-none data-[side=bottom]:slide-in-from-top-2 data-[side=inline-end]:slide-in-from-left-2 data-[side=inline-start]:slide-in-from-right-2 data-[side=left]:slide-in-from-right-2 data-[side=right]:slide-in-from-left-2 data-[side=top]:slide-in-from-bottom-2 data-open:animate-in data-open:fade-in-0 data-open:zoom-in-95 data-closed:animate-out data-closed:fill-mode-forwards data-closed:overflow-hidden data-closed:fade-out-0 data-closed:zoom-out-95"
      )}
      {...props}
      render={renderSlot("div", "dropdown-menu-content", props)}
      style={themeScopeStyle(scope.style, props.style)}
      />
  )
}

function DropdownMenuGroup({ ...props }: React.ComponentProps<typeof MenuGroup>) {
  return <MenuGroup data-slot="dropdown-menu-group" {...props} render={renderSlot("div", "dropdown-menu-group", props)} />
}

function DropdownMenuLabel({
  className,
  inset,
  ...props
}: React.ComponentProps<typeof MenuGroupLabel> & {
  inset?: boolean
}) {
  return (
    <MenuGroupLabel
      data-slot="dropdown-menu-label"
      data-inset={inset}
      className={cnState(className, "px-2 py-2.5 text-xs text-secondary data-inset:pl-8.5")}
      {...props}
      render={renderSlot("div", "dropdown-menu-label", props)}
    />
  )
}

function DropdownMenuItem({
  className,
  inset,
  variant = "default",
  ...props
}: React.ComponentProps<typeof MenuItem> & {
  inset?: boolean
  variant?: "default" | "destructive"
}) {
  return (
    <MenuItem
      data-slot="dropdown-menu-item"
      data-inset={inset}
      data-variant={variant}
      className={cnState(
        className,
        "group/dropdown-menu-item relative flex cursor-default items-center gap-2.5 rounded-element min-h-element-sm px-2 py-1 text-sm font-normal outline-hidden select-none focus-visible:focus-ring focus:bg-accent-muted focus:text-menu-focus data-inset:pl-8.5 data-[variant=destructive]:text-icon-red data-[variant=destructive]:focus:bg-danger-surface data-[variant=destructive]:focus:text-icon-red data-disabled:pointer-events-none data-disabled:opacity-50 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg]:text-secondary data-[variant=destructive]:[&_svg]:text-current [&_svg:not([class*='size-'])]:size-4"
      )}
      {...props}
      render={renderSlot("div", "dropdown-menu-item", props)}
    />
  )
}

function DropdownMenuSub({ ...props }: React.ComponentProps<typeof MenuSub>) {
  return <MenuSub data-slot="dropdown-menu-sub" {...props} />
}

function DropdownMenuSubTrigger({
  className,
  inset,
  children,
  ...props
}: Omit<React.ComponentProps<typeof MenuSubTrigger>, "children"> & { children?: React.ReactNode } & {
  inset?: boolean
}) {
  return (
    <MenuSubTrigger
      data-slot="dropdown-menu-sub-trigger"
      data-inset={inset}
      className={cnState(
        className,
        "flex cursor-default items-center gap-2 rounded-element min-h-element-sm px-2 py-1 text-sm font-normal outline-hidden select-none focus-visible:focus-ring focus:bg-accent-muted focus:text-menu-focus data-inset:pl-8.5 data-popup-open:bg-accent-muted data-popup-open:text-menu-focus data-open:bg-accent-muted data-open:text-menu-focus [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg]:text-secondary [&_svg:not([class*='size-'])]:size-4"
      )}
      {...props}
      render={renderSlot("div", "dropdown-menu-sub-trigger", props)}
    >
      {children}
      <HugeiconsIcon icon={ArrowRight01Icon} strokeWidth={2} aria-hidden="true" className="ml-auto" />
    </MenuSubTrigger>
  )
}

function DropdownMenuSubContent({
  align = "start",
  alignOffset,
  side,
  sideOffset = 0,
  className,
  ...props
}: React.ComponentProps<typeof DropdownMenuContent>) {
  const mobile = useIsMobile()
  return (
    <DropdownMenuContent
      data-slot="dropdown-menu-sub-content"
      className={cnState(
        className,
        "w-auto min-w-36 rounded-popover bg-popover p-1 text-primary surface-floating shadow-high border duration-fast-min ease-standard data-[side=bottom]:slide-in-from-top-2 data-[side=left]:slide-in-from-right-2 data-[side=right]:slide-in-from-left-2 data-[side=top]:slide-in-from-bottom-2 data-open:animate-in data-open:fade-in-0 data-open:zoom-in-95 data-closed:animate-out data-closed:fill-mode-forwards data-closed:fade-out-0 data-closed:zoom-out-95"
      )}
      align={align}
      alignOffset={alignOffset ?? (mobile ? 0 : -3)}
      side={side ?? (mobile ? "bottom" : "right")}
      sideOffset={sideOffset}
      {...props}
    />
  )
}

function DropdownMenuCheckboxItem({
  className,
  children,
  checked,
  inset,
  ...props
}: Omit<React.ComponentProps<typeof MenuCheckboxItem>, "children"> & { children?: React.ReactNode } & {
  inset?: boolean
}) {
  return (
    <MenuCheckboxItem
      data-slot="dropdown-menu-checkbox-item"
      data-inset={inset}
      className={cnState(
        className,
        "relative flex cursor-default items-center gap-2.5 rounded-element min-h-element-sm py-1 pr-8 pl-2 text-sm font-normal outline-hidden select-none focus-visible:focus-ring focus:bg-accent-muted focus:text-menu-focus data-inset:pl-8.5 data-disabled:pointer-events-none data-disabled:opacity-50 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg]:text-secondary [&_svg:not([class*='size-'])]:size-4"
      )}
      checked={checked}
      {...props}
      render={renderSlot("div", "dropdown-menu-checkbox-item", props)}
    >
      <span
        className="pointer-events-none absolute right-2 flex items-center justify-center"
        data-slot="dropdown-menu-checkbox-item-indicator"
      >
        <MenuItemIndicator>
          <HugeiconsIcon icon={Tick02Icon} strokeWidth={2} aria-hidden="true" />
        </MenuItemIndicator>
      </span>
      {children}
    </MenuCheckboxItem>
  )
}

function DropdownMenuRadioGroup({ ...props }: React.ComponentProps<typeof MenuRadioGroup>) {
  return <MenuRadioGroup {...props} render={renderSlot("div", "dropdown-menu-radio-group", props)} />
}

function DropdownMenuRadioItem({
  className,
  children,
  inset,
  onReselect,
  ...props
}: Omit<React.ComponentProps<typeof MenuRadioItem>, "children"> & { children?: React.ReactNode } & {
  inset?: boolean
  onReselect?: () => void
}) {
  return (
    <MenuRadioItem
      data-slot="dropdown-menu-radio-item"
      data-inset={inset}
      className={cnState(
        className,
        "relative flex cursor-default items-center gap-2.5 rounded-element min-h-element-sm py-1 pr-8 pl-2 text-sm font-normal outline-hidden select-none focus-visible:focus-ring focus:bg-accent-muted focus:text-menu-focus data-inset:pl-8.5 data-disabled:pointer-events-none data-disabled:opacity-50 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg]:text-secondary [&_svg:not([class*='size-'])]:size-4"
      )}
      {...props}
      onClick={event => {
        props.onClick?.(event)
        if (!event.defaultPrevented && event.currentTarget.getAttribute("aria-checked") === "true") onReselect?.()
      }}
      onKeyDown={event => {
        props.onKeyDown?.(event)
        if (onReselect && !event.defaultPrevented && !event.repeat && (event.key === "Enter" || event.key === " ") && event.currentTarget.getAttribute("aria-checked") === "true") onReselect()
      }}
      render={renderSlot("div", "dropdown-menu-radio-item", props)}
    >
      <span
        className="pointer-events-none absolute right-2 flex items-center justify-center"
        data-slot="dropdown-menu-radio-item-indicator"
      >
        <MenuItemIndicator>
          <HugeiconsIcon icon={Tick02Icon} strokeWidth={2} aria-hidden="true" />
        </MenuItemIndicator>
      </span>
      {children}
    </MenuRadioItem>
  )
}

function DropdownMenuSeparator({
  className,
  ...props
}: React.ComponentProps<typeof MenuSeparator>) {
  return (
    <MenuSeparator
      data-slot="dropdown-menu-separator"
      className={cnState(className, "-mx-1.5 my-1.5 h-px bg-divider")}
      {...props}
      render={renderSlot("div", "dropdown-menu-separator", props)}
    />
  )
}

function DropdownMenuShortcut({
  className,
  ...props
}: React.ComponentProps<"span">) {
  return (
    <span
      data-slot="dropdown-menu-shortcut"
      className={cn(
        "ml-auto text-xs tracking-widest text-secondary group-focus/dropdown-menu-item:text-menu-focus",
        className
      )}
      {...props}
    />
  )
}

function ScopedMenuContent({ className, style, ...props }: React.ComponentProps<typeof MenuContent>) {
  const scope = useThemeScopeProps()
  return <MenuContent {...scope} {...props} className={cnState(className, scope.className, "z-50")} style={themeScopeStyle(scope.style, style)} />
}

export {
  useHoverMenu,
  DropdownMenu,
  ScopedMenuContent,
  DropdownMenuTrigger,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuLabel,
  DropdownMenuItem,
  DropdownMenuCheckboxItem,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuSeparator,
  DropdownMenuShortcut,
  DropdownMenuSub,
  DropdownMenuSubTrigger,
  DropdownMenuSubContent,
}
