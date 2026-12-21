import { createContext, useContext } from "react";
import type { Layout } from "./theme";
export const LayoutCtx = createContext<Layout>("landscape");
export const useLayout = () => useContext(LayoutCtx);
