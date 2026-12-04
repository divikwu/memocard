import { createContext, useContext, useState, type ComponentProps } from 'react';
import { useIsMobile } from '../../src/hooks/use-mobile';
import { Popover, PopoverContent, PopoverTrigger } from '../components/popover';
import { Sheet, SheetCloseButton, SheetContent, SheetHeader, SheetTitle, SheetTrigger } from '../components/sheet';

const MobilePropertyContext = createContext(false);
const DismissPropertyContext = createContext<((event: KeyboardEvent) => void) | undefined>(undefined);

// Keep the property controllers' submit, cancellation and focus contracts while
// presenting their controlled popovers as modal sheets on H5.
export function PropertyPopover(props: Omit<ComponentProps<typeof Popover>, "onOpenChange"> & {
  onOpenChange?: (open: boolean, details: { reason: string; event?: Event; cancel(): void; canceled: boolean }) => void
}) {
  const mobile = useIsMobile();
  const [uncontrolledOpen, setUncontrolledOpen] = useState(props.defaultOpen ?? false);
  const open = props.open ?? uncontrolledOpen;
  const [session, setSession] = useState({ open, mobile });
  // Keep the closing root and its trigger mounted; adapt when the next session opens.
  if (session.open !== open) setSession({ open, mobile: open ? mobile : session.mobile });
  const presentation = session.mobile;
  const onOpenChange: NonNullable<typeof props.onOpenChange> = (next, details) => {
    props.onOpenChange?.(next, details);
    if (!details.canceled && props.open === undefined) setUncontrolledOpen(next);
  };
  const dismiss = (event: KeyboardEvent) => {
    const details = { reason: "escape-key", event, canceled: false, cancel() { this.canceled = true; } };
    props.onOpenChange?.(false, details);
    if (!details.canceled) setUncontrolledOpen(false);
  };
  return <DismissPropertyContext.Provider value={dismiss}><MobilePropertyContext.Provider value={presentation}>{presentation
    ? <Sheet open={open} onOpenChange={onOpenChange} onOpenChangeComplete={props.onOpenChangeComplete}>{props.children}</Sheet>
    : <Popover {...props} open={open} onOpenChange={onOpenChange} />}</MobilePropertyContext.Provider></DismissPropertyContext.Provider>;
}

export function PropertyPopoverTrigger(props: Omit<ComponentProps<typeof PopoverTrigger>, 'controller' | 'render' | 'className' | 'style' | 'children'> & { render?: React.ReactElement; children?: React.ReactNode }) {
  const mobile = useContext(MobilePropertyContext);
  return mobile ? <SheetTrigger {...props} /> : <PopoverTrigger {...props} />;
}

export function PropertyPopoverContent(props: Omit<ComponentProps<typeof PopoverContent>, "children"> & { children?: React.ReactNode }) {
  const mobile = useContext(MobilePropertyContext);
  const dismiss = useContext(DismissPropertyContext);
  if (!mobile) return <PopoverContent {...props} onKeyDownCapture={event => {
    props.onKeyDownCapture?.(event);
    if (!event.defaultPrevented && !event.nativeEvent.isComposing && event.key === "Escape" && event.target instanceof Element && event.target.closest(".note-tag-editor") && event.target.closest('[role="dialog"],[role="alertdialog"],[role="menu"]') === event.currentTarget) {
      event.preventDefault();
      event.stopPropagation();
      dismiss?.(event.nativeEvent);
    }
  }} />;
  const title = props['aria-label'] ?? '编辑属性';
  return <SheetContent side="bottom" className="ui-property-sheet" showCloseButton={false} swipeToClose
    initialFocus={props.initialFocus} finalFocus={props.finalFocus} aria-describedby={undefined}>
    <SheetHeader><SheetTitle>{title}</SheetTitle><SheetCloseButton aria-label={`关闭${title}`} /></SheetHeader>
    <div className={`ui-property-sheet-body ${typeof props.className === 'string' ? props.className : ''}`} onKeyDown={props.onKeyDown} onKeyDownCapture={props.onKeyDownCapture} onPointerDownCapture={props.onPointerDownCapture}>
      {props.children}
    </div>
  </SheetContent>;
}
