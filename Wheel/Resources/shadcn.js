// The parts of shadcn/ui that Claude's React apps use most, written small. An app gets the ones it imports as files of its own.

// FILE card
const part = (Tag, base) => ({ className = "", ...rest }) => <Tag className={`${base} ${className}`} {...rest} />;
export const Card = part("div", "rounded-xl border border-gray-200 bg-white text-gray-950 shadow-sm");
export const CardHeader = part("div", "flex flex-col space-y-1.5 p-6");
export const CardTitle = part("h3", "font-semibold leading-none tracking-tight");
export const CardDescription = part("p", "text-sm text-gray-500");
export const CardContent = part("div", "p-6 pt-0");
export const CardFooter = part("div", "flex items-center p-6 pt-0");

// FILE button
import { cloneElement } from "react";
const LOOKS = {
  default: "bg-gray-900 text-white active:bg-gray-700", destructive: "bg-red-600 text-white active:bg-red-700", outline: "border border-gray-300 bg-transparent active:bg-gray-100",
  secondary: "bg-gray-100 text-gray-900 active:bg-gray-200", ghost: "active:bg-gray-100", link: "text-gray-900 underline-offset-4 underline",
};
const SIZES = { default: "h-10 px-4 py-2", sm: "h-9 rounded-md px-3", lg: "h-11 rounded-md px-8", icon: "h-10 w-10" };
export const buttonVariants = ({ variant = "default", size = "default", className = "" } = {}) =>
  `inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-md text-sm font-medium transition-colors disabled:pointer-events-none disabled:opacity-50 ${LOOKS[variant ?? "default"]} ${SIZES[size ?? "default"]} ${className}`;
export const Button = ({ variant, size, className, asChild, children, ...rest }) => {
  const names = buttonVariants({ variant, size, className });
  return asChild ? cloneElement(children, { ...rest, className: `${names} ${children.props.className ?? ""}` }) : <button className={names} {...rest}>{children}</button>;
};

// FILE input
export const Input = ({ className = "", ...rest }) =>
  <input className={`flex h-10 w-full rounded-md border border-gray-300 bg-transparent px-3 py-2 text-base placeholder:text-gray-400 focus:outline-none focus:ring-2 focus:ring-gray-400 disabled:opacity-50 ${className}`} {...rest} />;

// FILE textarea
export const Textarea = ({ className = "", ...rest }) =>
  <textarea className={`flex min-h-[80px] w-full rounded-md border border-gray-300 bg-transparent px-3 py-2 text-base placeholder:text-gray-400 focus:outline-none focus:ring-2 focus:ring-gray-400 disabled:opacity-50 ${className}`} {...rest} />;

// FILE label
export const Label = ({ className = "", ...rest }) => <label className={`text-sm font-medium leading-none ${className}`} {...rest} />;

// FILE badge
const LOOKS = { default: "border-transparent bg-gray-900 text-white", secondary: "border-transparent bg-gray-100 text-gray-900", destructive: "border-transparent bg-red-600 text-white", outline: "border-gray-300" };
export const badgeVariants = ({ variant = "default" } = {}) => LOOKS[variant];
export const Badge = ({ variant = "default", className = "", ...rest }) =>
  <div className={`inline-flex items-center rounded-full border px-2.5 py-0.5 text-xs font-semibold ${LOOKS[variant]} ${className}`} {...rest} />;

// FILE alert
export const Alert = ({ variant, className = "", ...rest }) =>
  <div role="alert" className={`relative w-full rounded-lg border p-4 ${variant === "destructive" ? "border-red-300 text-red-700" : "border-gray-200"} ${className}`} {...rest} />;
export const AlertTitle = ({ className = "", ...rest }) => <h5 className={`mb-1 font-medium leading-none tracking-tight ${className}`} {...rest} />;
export const AlertDescription = ({ className = "", ...rest }) => <div className={`text-sm ${className}`} {...rest} />;

// FILE progress
export const Progress = ({ value = 0, className = "", ...rest }) =>
  <div role="progressbar" aria-valuenow={value} className={`relative h-3 w-full overflow-hidden rounded-full bg-gray-200 ${className}`} {...rest}>
    <div className="h-full bg-gray-900 transition-all" style={{ width: `${Math.min(100, Math.max(0, value ?? 0))}%` }} />
  </div>;

// FILE separator
export const Separator = ({ orientation = "horizontal", className = "", decorative, ...rest }) =>
  <div className={`shrink-0 bg-gray-200 ${orientation === "horizontal" ? "h-px w-full" : "h-full w-px"} ${className}`} {...rest} />;

// FILE switch
import { useState } from "react";
export const Switch = ({ checked, defaultChecked = false, onCheckedChange, className = "", ...rest }) => {
  const [own, setOwn] = useState(defaultChecked), on = checked ?? own;
  return <button type="button" role="switch" aria-checked={on} onClick={() => { setOwn(!on); onCheckedChange?.(!on); }}
    className={`inline-flex h-6 w-11 shrink-0 items-center rounded-full p-0.5 transition-colors ${on ? "bg-gray-900" : "bg-gray-300"} ${className}`} {...rest}>
    <span className={`block h-5 w-5 rounded-full bg-white shadow transition-transform ${on ? "translate-x-5" : ""}`} />
  </button>;
};

// FILE checkbox
import { useState } from "react";
export const Checkbox = ({ checked, defaultChecked = false, onCheckedChange, className = "", ...rest }) => {
  const [own, setOwn] = useState(defaultChecked), on = checked ?? own;
  return <button type="button" role="checkbox" aria-checked={on} onClick={() => { setOwn(!on); onCheckedChange?.(!on); }}
    className={`h-5 w-5 shrink-0 rounded border border-gray-900 text-xs leading-none ${on ? "bg-gray-900 text-white" : ""} ${className}`} {...rest}>{on ? "✓" : ""}</button>;
};

// FILE slider
import { useState } from "react";
export const Slider = ({ value, defaultValue = [0], min = 0, max = 100, step = 1, onValueChange, onValueCommit, className = "", ...rest }) => {
  const [own, setOwn] = useState(defaultValue), now = (value ?? own)[0];
  const change = (e) => { const next = [Number(e.target.value)]; setOwn(next); onValueChange?.(next); };
  return <input type="range" min={min} max={max} step={step} value={now} onChange={change} onPointerUp={(e) => onValueCommit?.([Number(e.target.value)])} className={`w-full accent-gray-900 ${className}`} {...rest} />;
};

// FILE tabs
import { createContext, useContext, useState } from "react";
const Now = createContext(null);
export const Tabs = ({ value, defaultValue, onValueChange, className = "", ...rest }) => {
  const [own, setOwn] = useState(defaultValue);
  return <Now.Provider value={[value ?? own, (next) => { setOwn(next); onValueChange?.(next); }]}><div className={className} {...rest} /></Now.Provider>;
};
export const TabsList = ({ className = "", ...rest }) => <div role="tablist" className={`inline-flex h-10 items-center justify-center rounded-md bg-gray-100 p-1 text-gray-500 ${className}`} {...rest} />;
export const TabsTrigger = ({ value, className = "", ...rest }) => {
  const [now, set] = useContext(Now), on = now === value;
  return <button type="button" role="tab" aria-selected={on} onClick={() => set(value)} className={`inline-flex items-center justify-center whitespace-nowrap rounded-sm px-3 py-1.5 text-sm font-medium transition-all ${on ? "bg-white text-gray-950 shadow-sm" : ""} ${className}`} {...rest} />;
};
export const TabsContent = ({ value, className = "", ...rest }) => useContext(Now)[0] === value ? <div role="tabpanel" className={`mt-2 ${className}`} {...rest} /> : null;

// FILE select
import { Children, createContext, useContext, useState } from "react";
const Choice = createContext(null);
const items = (kids) => Children.toArray(kids).flatMap((kid) => !kid?.props ? [] : kid.type === SelectItem ? [kid] : items(kid.props.children));
export const Select = ({ value, defaultValue = "", onValueChange, disabled, children }) => {
  const [own, setOwn] = useState(defaultValue);
  return <Choice.Provider value={{ now: value ?? own, set: (next) => { setOwn(next); onValueChange?.(next); }, options: items(children), disabled }}>{children}</Choice.Provider>;
};
export const SelectTrigger = ({ className = "", children, ...rest }) => {
  const { now, set, options, disabled } = useContext(Choice);
  return <span className={`relative flex h-10 w-full items-center justify-between rounded-md border border-gray-300 px-3 py-2 text-sm ${className}`} {...rest}>
    {children}<span aria-hidden="true">⌄</span>
    <select disabled={disabled} value={now} onChange={(e) => set(e.target.value)} className="absolute inset-0 h-full w-full opacity-0">
      <option value="" disabled />{options.map((o) => <option key={o.props.value} value={o.props.value}>{Children.toArray(o.props.children).filter((x) => typeof x !== "object").join("")}</option>)}
    </select>
  </span>;
};
export const SelectValue = ({ placeholder }) => { const { now, options } = useContext(Choice); return <span>{options.find((o) => o.props.value === now)?.props.children ?? placeholder}</span>; };
export const SelectContent = () => null;
export const SelectGroup = ({ children }) => children;
export const SelectLabel = () => null;
export const SelectItem = () => null;

// FILE dialog
import { cloneElement, createContext, useContext, useState } from "react";
const Open = createContext(null);
export const Dialog = ({ open, defaultOpen = false, onOpenChange, children }) => {
  const [own, setOwn] = useState(defaultOpen);
  return <Open.Provider value={[open ?? own, (next) => { setOwn(next); onOpenChange?.(next); }]}>{children}</Open.Provider>;
};
const Opens = (to) => ({ asChild, children, ...rest }) => {
  const [, set] = useContext(Open), tap = { onClick: (e) => { children?.props?.onClick?.(e); set(to); } };
  return asChild ? cloneElement(children, { ...rest, ...tap }) : <button type="button" {...rest} {...tap}>{children}</button>;
};
export const DialogTrigger = Opens(true);
export const DialogClose = Opens(false);
export const DialogContent = ({ className = "", children, ...rest }) => {
  const [open, set] = useContext(Open);
  return open ? <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4" onClick={() => set(false)}>
    <div role="dialog" aria-modal="true" onClick={(e) => e.stopPropagation()} className={`relative grid max-h-[85vh] w-full max-w-lg gap-4 overflow-auto rounded-lg bg-white p-6 text-gray-950 shadow-lg ${className}`} {...rest}>
      {children}<button type="button" aria-label="Close" onClick={() => set(false)} className="absolute right-2 top-2 h-10 w-10 text-lg opacity-60">×</button>
    </div>
  </div> : null;
};
const part = (Tag, base) => ({ className = "", ...rest }) => <Tag className={`${base} ${className}`} {...rest} />;
export const DialogHeader = part("div", "flex flex-col space-y-1.5");
export const DialogFooter = part("div", "flex flex-col-reverse gap-2 sm:flex-row sm:justify-end");
export const DialogTitle = part("h2", "text-lg font-semibold leading-none tracking-tight");
export const DialogDescription = part("p", "text-sm text-gray-500");
