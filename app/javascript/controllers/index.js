// Register critical instant-boot controllers eagerly so first-tap nav feedback,
// loading skeletons, and on-screen keyboard handling never wait on a lazy fetch,
// then lazy load every other controller as it appears in the DOM.

import { lazyLoadControllersFrom } from "@hotwired/stimulus-loading";
import { application } from "controllers/application";
import NavPressController from "controllers/nav_press_controller";
import ScreenSkeletonController from "controllers/screen_skeleton_controller";
import ViewportController from "controllers/viewport_controller";

application.register("nav-press", NavPressController);
application.register("screen-skeleton", ScreenSkeletonController);
application.register("viewport", ViewportController);

lazyLoadControllersFrom("controllers", application);
