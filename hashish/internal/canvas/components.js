(function (require, module, exports) {
  'use strict';
  const {defineFacet} = require('@hashish/vroom/map');
  exports.default = defineFacet(slot => slot.action('components'));
})
