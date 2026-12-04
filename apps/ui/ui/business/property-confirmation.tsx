import { HugeiconsIcon } from "@hugeicons/react";
import Cancel01Icon from "@hugeicons/core-free-icons/Cancel01Icon";
import { Button } from "../components/button";
import { Children, type ComponentProps } from 'react';
import { AlertDialogBackdrop, AlertDialogClose, AlertDialogContent } from '@ui-sdk/react/alert-dialog';
import { useIsMobile } from '../../src/hooks/use-mobile';
import { SheetHeader, SheetPopup } from '../components/sheet';
import { cnState } from '../lib/utils';
import { themeScopeStyle, useThemeScopeProps } from '../components/theme-scope';

export function PropertyConfirmationBackdrop({ className, style, ...props }: ComponentProps<typeof AlertDialogBackdrop>) {
  const scope = useThemeScopeProps();
  return <AlertDialogBackdrop {...scope} {...props} className={cnState(className, scope.className)} style={themeScopeStyle(scope.style, style)} />;
}

// AlertDialog retains its dismissal and confirmation semantics; only its shell changes.
export function PropertyConfirmationPopup({ children, className, ...props }: Omit<ComponentProps<typeof AlertDialogContent>, "children"> & { children?: React.ReactNode }) {
  const mobile = useIsMobile();
  const scope = useThemeScopeProps();
  if (!mobile) return <AlertDialogContent {...scope} {...props} className={cnState(className, scope.className)} style={themeScopeStyle(scope.style, props.style)}>{children}</AlertDialogContent>;
  const [title, ...body] = Children.toArray(children);
  return <SheetPopup popupComponent={AlertDialogContent} close={AlertDialogClose} {...props} side="bottom" swipeToClose showCloseButton={false} className={cnState(className, 'ui-property-confirm-sheet')}>
    <SheetHeader>{title}<AlertDialogClose render={<Button variant="ghost" size="icon" aria-label="取消确认" />}><HugeiconsIcon icon={Cancel01Icon} aria-hidden="true" /></AlertDialogClose></SheetHeader>
    <div className="ui-property-confirm-body">{body}</div>
  </SheetPopup>;
}
