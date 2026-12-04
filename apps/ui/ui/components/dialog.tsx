// Adapted from shadcn/ui base-luma (MIT); see design/licenses/shadcn-ui.txt and design/themes/ui-luma.sources.json.
"use client"

import { renderSlot } from "./part-render"
import { ThemeScope, themeScopeStyle, useThemeScopeProps } from "./theme-scope"
import * as React from "react"
import { Dialog as DialogPrimitive, DialogBackdrop, DialogClose as DialogClosePrimitive, DialogContent as DialogContentPrimitive, DialogDescription as DialogDescriptionPrimitive, DialogTitle as DialogTitlePrimitive, DialogTrigger as DialogTriggerPrimitive } from "@ui-sdk/react/dialog"
import { cn, cnState } from "../lib/utils"

import { Button } from "./button"
import { ActionGroup, useMobileActionGroup } from "./action-group"
import { HugeiconsIcon } from "@hugeicons/react"
import Cancel01Icon from "@hugeicons/core-free-icons/Cancel01Icon"

function Dialog({ ...props }: React.ComponentProps<typeof DialogPrimitive>) {
  return <DialogPrimitive container={globalThis.document?.body} data-slot="dialog" {...props} />
}

function DialogTrigger({ ...props }: React.ComponentProps<typeof DialogTriggerPrimitive>) {
  return <DialogTriggerPrimitive data-slot="dialog-trigger" {...props} />
}

function DialogClose({ ...props }: React.ComponentProps<typeof DialogClosePrimitive>) {
  return <DialogClosePrimitive data-slot="dialog-close" {...props} />
}

function DialogOverlay({
  className,
  ...props
}: React.ComponentProps<typeof DialogBackdrop>) {
  const scope = useThemeScopeProps()
  return (
    <DialogBackdrop
      {...scope}
      data-slot="dialog-overlay"
      className={cnState(
        className, scope.className,
        "fixed inset-0 isolate z-50 bg-overlay duration-fast-min ease-standard supports-backdrop-filter:backdrop-blur-sm data-open:animate-in data-open:fade-in-0 data-closed:animate-out data-closed:fill-mode-forwards data-closed:fade-out-0"
      )}
      {...props}
      render={renderSlot("div", "dialog-overlay", props)}
    />
  )
}

function ScopedDialogPopup({ className, style, ...props }: Omit<React.ComponentProps<typeof DialogContentPrimitive>, "children"> & { children?: React.ReactNode }) {
  const scope = useThemeScopeProps()
  return <DialogContentPrimitive {...scope} {...props} className={cnState(className, scope.className)} style={themeScopeStyle(scope.style, style)} />
}

function DialogContent({
  className,
  children,
  showCloseButton = true,
  "data-ui-theme": theme,
  ...props
}: Omit<React.ComponentProps<typeof DialogContentPrimitive>, "children"> & { children?: React.ReactNode } & {
  showCloseButton?: boolean
  "data-ui-theme"?: "light" | "dark"
}) {
  const grouped = useMobileActionGroup()
  const closeButton = <DialogClosePrimitive
    data-slot="dialog-close"
    render={<Button variant={grouped ? "ghost" : "secondary"} className={grouped ? undefined : "absolute top-4 right-4"} size={grouped ? "icon" : "icon-sm"} />}
  >
    <HugeiconsIcon icon={Cancel01Icon} strokeWidth={2} aria-hidden="true" />
    <span className="sr-only">关闭</span>
  </DialogClosePrimitive>
  return (
    <ThemeScope value={{ mode: theme }}>
      <DialogOverlay className={theme ? "ui-theme" : undefined} data-ui-theme={theme} />
      <ScopedDialogPopup
        data-slot="dialog-content"
        className={cnState(
          className,
          "fixed top-1/2 left-1/2 z-50 grid max-h-[calc(100dvh-2rem)] w-full overflow-y-auto overscroll-contain break-words max-w-[calc(100%-2rem)] -translate-x-1/2 -translate-y-1/2 gap-6 rounded-page bg-popover p-6 text-sm text-primary surface-floating shadow-high border duration-fast-min ease-standard outline-none sm:max-w-md data-open:animate-in data-open:fade-in-0 data-open:zoom-in-95 data-closed:animate-out data-closed:fill-mode-forwards data-closed:fade-out-0 data-closed:zoom-out-95",
          grouped && "gap-4 p-4",
          showCloseButton && (grouped ? "[&>[data-slot=dialog-header]]:min-h-10 [&>[data-slot=dialog-header]]:justify-center [&>[data-slot=dialog-header]]:pr-12" : "[&>[data-slot=dialog-header]]:pr-6")
        )}
        {...props}
      >
        {children}
        {showCloseButton && (
          grouped ? <ActionGroup className="absolute top-4 right-4">{closeButton}</ActionGroup> : closeButton
        )}
      </ScopedDialogPopup>
    </ThemeScope>
  )
}

function DialogHeader({ className, ...props }: React.ComponentProps<"div">) {
  return (
    <div
      data-slot="dialog-header"
      className={cn("flex flex-col gap-1.5", className)}
      {...props}
    />
  )
}

function DialogFooter({
  className,
  showCloseButton = false,
  children,
  ...props
}: React.ComponentProps<"div"> & {
  showCloseButton?: boolean
}) {
  return (
    <div
      data-slot="dialog-footer"
      className={cn(
        "flex flex-col-reverse gap-2 sm:flex-row sm:justify-end",
        className
      )}
      {...props}
    >
      {children}
      {showCloseButton && (
        <DialogClosePrimitive render={<Button variant="outline" />}>
          关闭
        </DialogClosePrimitive>
      )}
    </div>
  )
}

function DialogTitle({ className, ...props }: React.ComponentProps<typeof DialogTitlePrimitive>) {
  return (
    <DialogTitlePrimitive
      data-slot="dialog-title"
      className={cnState(className, "font-heading text-base leading-none font-medium")}
      {...props}
    />
  )
}

function DialogDescription({
  className,
  ...props
}: React.ComponentProps<typeof DialogDescriptionPrimitive>) {
  return (
    <DialogDescriptionPrimitive
      data-slot="dialog-description"
      className={cnState(className, "text-sm text-secondary *:[a]:underline *:[a]:underline-offset-3 *:[a]:hover:text-primary")}
      {...props}
    />
  )
}

export {
  Dialog,
  DialogClose,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogOverlay,
  DialogTitle,
  DialogTrigger,
}
