// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/licenses/shadcn-preview-02.md.
"use client"

import { renderSlot } from "./part-render"
import { themeScopeStyle, useThemeScopeProps } from "./theme-scope"
import * as React from "react"
import { Combobox as ComboboxPrimitive, ComboboxChip as ComboboxChipPrimitive, ComboboxChipRemove, ComboboxChips as ComboboxChipsPrimitive, ComboboxClear as ComboboxClearPrimitive, ComboboxContent as ComboboxContentPrimitive, ComboboxEmpty as ComboboxEmptyPrimitive, ComboboxGroup as ComboboxGroupPrimitive, ComboboxGroupLabel, ComboboxInput as ComboboxInputPrimitive, ComboboxItem as ComboboxItemPrimitive, ComboboxItemIndicator, ComboboxItems, ComboboxList as ComboboxListPrimitive, ComboboxSeparator as ComboboxSeparatorPrimitive, ComboboxTrigger as ComboboxTriggerPrimitive, ComboboxValue as ComboboxValuePrimitive } from "@ui-sdk/react/combobox"
import { cn, cnState } from "@ui/lib/utils"

import { Button } from "@ui/components/button"
import {
  InputGroup,
  InputGroupAddon,
  InputGroupButton,
  InputGroupInput,
} from "@ui/components/input-group"
import { IconPlaceholder } from "@ui/showcase-icons"

const Combobox = ComboboxPrimitive

function ComboboxValue({ ...props }: React.ComponentProps<typeof ComboboxValuePrimitive>) {
  return <ComboboxValuePrimitive data-slot="combobox-value" {...props} />
}

function ComboboxTrigger({
  className,
  children,
  "aria-label": ariaLabel = "切换选项",
  ...props
}: Omit<React.ComponentProps<typeof ComboboxTriggerPrimitive>, "children"> & { children?: React.ReactNode }) {
  return (
    <ComboboxTriggerPrimitive
      data-slot="combobox-trigger"
      aria-label={ariaLabel}
      className={cnState(className, "focus-visible:focus-ring [&_svg:not([class*='size-'])]:size-4")}
      {...props}
    >
      {children}
      <IconPlaceholder
        lucide="ChevronDownIcon"
        tabler="IconChevronDown"
        hugeicons="ArrowDown01Icon"
        phosphor="CaretDownIcon"
        remixicon="RiArrowDownSLine"
        className="pointer-events-none size-4 text-control-secondary"
      />
    </ComboboxTriggerPrimitive>
  )
}

function ComboboxClear({
  className,
  "aria-label": ariaLabel = "清除选择",
  ...props
}: React.ComponentProps<typeof ComboboxClearPrimitive>) {
  return (
    <ComboboxClearPrimitive
      data-slot="combobox-clear"
      aria-label={ariaLabel}
      render={<InputGroupButton variant="ghost" size="icon-xs" />}
      className={cnState(className)}
      {...props}
    >
      <IconPlaceholder
        lucide="XIcon"
        tabler="IconX"
        hugeicons="Cancel01Icon"
        phosphor="XIcon"
        remixicon="RiCloseLine"
        className="pointer-events-none"
      />
    </ComboboxClearPrimitive>
  )
}

function ComboboxInput({
  className,
  children,
  disabled = false,
  showTrigger = true,
  showClear = false,
  triggerAriaLabel,
  clearAriaLabel,
  ...props
}: Omit<React.ComponentProps<typeof ComboboxInputPrimitive>, "children"> & { children?: React.ReactNode } & {
  showTrigger?: boolean
  showClear?: boolean
  triggerAriaLabel?: string
  clearAriaLabel?: string
}) {
  return (
    <InputGroup className={cn("w-auto", typeof className === "string" ? className : undefined)}>
      <ComboboxInputPrimitive
        className={typeof className === "function" ? className : undefined}
        render={<InputGroupInput data-slot="input-group-control" disabled={disabled} />}
        {...props}
      />
      <InputGroupAddon align="inline-end">
        {showTrigger && (
          <InputGroupButton
            size="icon-xs"
            variant="ghost"
            render={<ComboboxTrigger />}
            aria-label={triggerAriaLabel}
            data-slot="input-group-button"
            className="group-has-data-[slot=combobox-clear]/input-group:hidden data-pressed:bg-transparent"
            disabled={disabled}
          />
        )}
        {showClear && <ComboboxClear disabled={disabled} aria-label={clearAriaLabel} />}
      </InputGroupAddon>
      {children}
    </InputGroup>
  )
}

function ComboboxContent({
  className,
  side = "bottom",
  sideOffset = 6,
  align = "start",
  alignOffset = 0,
  anchor,
  ...props
}: React.ComponentProps<typeof ComboboxContentPrimitive>) {
  const scope = useThemeScopeProps()
  return (
    <ComboboxContentPrimitive
      {...scope}
      side={side}
      sideOffset={sideOffset}
      align={align}
      alignOffset={alignOffset}
      anchor={anchor}
      data-slot="combobox-content"
      data-chips={!!anchor}
      className={cnState(className, scope.className, "isolate z-50",
        "group/combobox-content relative max-h-(--available-height) w-(--anchor-width) max-w-(--available-width) min-w-[calc(var(--anchor-width)+--spacing(7))] origin-(--transform-origin) overflow-hidden rounded-popover bg-popover text-primary surface-floating shadow-high border duration-fast-min ease-standard data-[chips=true]:min-w-(--anchor-width) data-[side=bottom]:slide-in-from-top-2 data-[side=inline-end]:slide-in-from-left-2 data-[side=inline-start]:slide-in-from-right-2 data-[side=left]:slide-in-from-right-2 data-[side=right]:slide-in-from-left-2 data-[side=top]:slide-in-from-bottom-2 *:data-[slot=input-group]:m-1.5 *:data-[slot=input-group]:mb-0 *:data-[slot=input-group]:h-element-sm *:data-[slot=input-group]:border-border-strong *:data-[slot=input-group]:shadow-none data-open:animate-in data-open:fade-in-0 data-open:zoom-in-95 data-closed:animate-out data-closed:fill-mode-forwards data-closed:fade-out-0 data-closed:zoom-out-95"
      )}
      {...props}
      style={themeScopeStyle(scope.style, props.style)}
      />
  )
}

function ComboboxList({ className, ...props }: React.ComponentProps<typeof ComboboxListPrimitive>) {
  return (
    <ComboboxListPrimitive
      data-slot="combobox-list"
      className={cnState(
        className,
        "no-scrollbar max-h-[min(calc(--spacing(72)---spacing(9)),calc(var(--available-height)---spacing(9)))] scroll-py-1.5 overflow-y-auto overscroll-contain p-1.5 data-empty:p-0"
      )}
      {...props}
    />
  )
}

function ComboboxItem({
  className,
  children,
  ...props
}: Omit<React.ComponentProps<typeof ComboboxItemPrimitive>, "children"> & { children?: React.ReactNode }) {
  return (
    <ComboboxItemPrimitive
      data-slot="combobox-item"
      className={cnState(
        className,
        "relative flex w-full cursor-default items-center gap-2.5 rounded-element min-h-element-sm py-1 pr-8 pl-3 text-sm font-normal outline-hidden focus-visible:focus-ring select-none data-highlighted:bg-accent-muted data-highlighted:text-menu-focus data-disabled:pointer-events-none data-disabled:opacity-50 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg]:text-secondary [&_svg:not([class*='size-'])]:size-4"
      )}
      {...props}
    >
      {children}
      <ComboboxItemIndicator
        render={
          <span className="pointer-events-none absolute right-2 flex size-4 items-center justify-center" />
        }
      >
        <IconPlaceholder
          lucide="CheckIcon"
          tabler="IconCheck"
          hugeicons="Tick02Icon"
          phosphor="CheckIcon"
          remixicon="RiCheckLine"
          className="pointer-events-none"
        />
      </ComboboxItemIndicator>
    </ComboboxItemPrimitive>
  )
}

function ComboboxGroup({ className, ...props }: React.ComponentProps<typeof ComboboxGroupPrimitive>) {
  return (
    <ComboboxGroupPrimitive
      data-slot="combobox-group"
      className={cnState(className)}
      {...props}
    />
  )
}

function ComboboxLabel({
  className,
  ...props
}: React.ComponentProps<typeof ComboboxGroupLabel>) {
  return (
    <ComboboxGroupLabel
      data-slot="combobox-label"
      className={cnState(className, "px-3 py-2.5 text-xs text-secondary")}
      {...props}
      render={renderSlot("div", "combobox-label", props)}
    />
  )
}

function ComboboxCollection({ ...props }: React.ComponentProps<typeof ComboboxItems>) {
  return (
    <ComboboxItems data-slot="combobox-collection" {...props} />
  )
}

function ComboboxEmpty({ className, ...props }: React.ComponentProps<typeof ComboboxEmptyPrimitive>) {
  return (
    <ComboboxEmptyPrimitive
      data-slot="combobox-empty"
      className={cnState(
        className,
        "hidden w-full justify-center py-2 text-center text-sm text-secondary group-data-empty/combobox-content:flex"
      )}
      {...props}
    />
  )
}

function ComboboxSeparator({
  className,
  ...props
}: React.ComponentProps<typeof ComboboxSeparatorPrimitive>) {
  return (
    <ComboboxSeparatorPrimitive
      data-slot="combobox-separator"
      className={cnState(className, "-mx-1.5 my-1.5 h-px bg-divider")}
      {...props}
    />
  )
}

function ComboboxChips({
  className,
  ...props
}: React.ComponentPropsWithRef<typeof ComboboxChipsPrimitive> &
  React.ComponentProps<typeof ComboboxChipsPrimitive>) {
  return (
    <ComboboxChipsPrimitive
      data-slot="combobox-chips"
      className={cnState(
        className,
        "flex min-h-element-md flex-wrap items-center gap-1.5 rounded-control border border-transparent bg-control bg-clip-padding px-3 py-1.5 text-sm transition-[color,box-shadow,background-color] has-[[data-slot=combobox-chip-input]:focus-visible]:focus-ring has-aria-invalid:border-control-error-border has-aria-invalid:ring-3 has-aria-invalid:ring-control-error-ring has-data-[slot=combobox-chip]:px-1.5"
      )}
      {...props}
    />
  )
}

function ComboboxChip({
  className,
  children,
  showRemove = true,
  removeAriaLabel,
  ...props
}: Omit<React.ComponentProps<typeof ComboboxChipPrimitive>, "children"> & { children?: React.ReactNode } & {
  showRemove?: boolean
  removeAriaLabel?: string
}) {
  const text = typeof children === "string" || typeof children === "number"
    ? String(children).trim()
    : ""
  const removeLabel = removeAriaLabel ?? (text ? `移除 ${text}` : "移除选项")

  return (
    <ComboboxChipPrimitive
      data-slot="combobox-chip"
      className={cnState(
        className,
        "flex h-[calc(--spacing(5.5))] w-fit items-center justify-center gap-1 rounded-3xl bg-neutral px-2 text-xs font-medium whitespace-nowrap text-primary has-disabled:pointer-events-none has-disabled:cursor-not-allowed has-disabled:opacity-50 has-data-[slot=combobox-chip-remove]:pr-0"
      )}
      {...props}
    >
      {children}
      {showRemove && (
        <ComboboxChipRemove
          aria-label={removeLabel}
          render={<Button variant="ghost" size="icon-xs" />}
          className="-ml-1 opacity-50 hover:opacity-100"
          data-slot="combobox-chip-remove"
        >
          <IconPlaceholder
            lucide="XIcon"
            tabler="IconX"
            hugeicons="Cancel01Icon"
            phosphor="XIcon"
            remixicon="RiCloseLine"
            className="pointer-events-none"
          />
        </ComboboxChipRemove>
      )}
    </ComboboxChipPrimitive>
  )
}

function ComboboxChipsInput({
  className,
  ...props
}: Omit<React.ComponentProps<typeof ComboboxInputPrimitive>, "children"> & { children?: React.ReactNode }) {
  return (
    <ComboboxInputPrimitive
      render={renderSlot("input", "combobox-chip-input", props)}
      className={cnState(className, "min-w-16 flex-1 outline-none placeholder:text-control-secondary")}
      {...props}
    />
  )
}

function useComboboxAnchor() {
  return React.useRef<HTMLDivElement | null>(null)
}

export {
  Combobox,
  ComboboxInput,
  ComboboxContent,
  ComboboxList,
  ComboboxItem,
  ComboboxGroup,
  ComboboxLabel,
  ComboboxCollection,
  ComboboxEmpty,
  ComboboxSeparator,
  ComboboxChips,
  ComboboxChip,
  ComboboxChipsInput,
  ComboboxTrigger,
  ComboboxValue,
  useComboboxAnchor,
}
